import AppKit
import FinderSync
import ObjectiveC

// Fail a single preference domain at its persistence boundary without changing
// any real container permissions. All other calls go through Core Foundation.
private var refusedDomain: String?
func CFPreferencesSynchronize(_ domain: CFString, _ user: CFString, _ host: CFString) -> Bool {
    if domain as String == refusedDomain,
       CFPreferencesCopyValue("interfaceLanguage.v1" as CFString, domain, user, host) as? String == "en" {
        return false
    }
    return CoreFoundation.CFPreferencesSynchronize(domain, user, host)
}

private struct CheckFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailure(message) }
}

@main
struct MenuSettingsTests {
    static let terminal = MenuApplication(bundleID: "com.apple.Terminal", name: "Terminal", isEnabled: true)
    static let custom = MenuApplication(bundleID: "com.apple.finder", name: "Fixture Finder", isEnabled: true)
    static let missing = MenuApplication(bundleID: "local.dirtap.test.nonexistent", name: "Missing", isEnabled: true)
    static let presets = [terminal, MenuApplication(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code", isEnabled: false),
                         MenuApplication(bundleID: "com.googlecode.iterm2", name: "iTerm2", isEnabled: false)]
    static let appKey = MenuPreferences.Key.applications.rawValue
    static let languageKey = MenuPreferences.Key.language.rawValue

    static var disabled: [MenuApplication] {
        presets.map { MenuApplication(bundleID: $0.bundleID, name: $0.name, isEnabled: false) }
    }

    static var edited: [MenuApplication] {
        var apps = disabled
        apps[1].isEnabled = true
        apps.insert(custom, at: 0)
        return apps
    }

    static func expectedTitles(chinese: Bool) -> [String] {
        chinese ? ["用 Fixture Finder 打开此文件夹", "在此处打开终端"] : ["Open Folder with Fixture Finder", "Open Terminal Here"]
    }

    static func titles(_ finder: FinderSync) -> [String] {
        finder.menu(for: .contextualMenuForContainer)?.items.map(\.title) ?? []
    }

    static func checkRejectedSettings(group: UserDefaults) throws {
        let finder = FinderSync()
        let invalidRows = [
            [terminal, MenuApplication(bundleID: terminal.bundleID.uppercased(), name: "Duplicate", isEnabled: true)],
            [MenuApplication(bundleID: "com.example.Test", name: " \t", isEnabled: false)],
            [MenuApplication(bundleID: "com.example.Test", name: "Line\nBreak", isEnabled: true)],
            [MenuApplication(bundleID: "", name: "Missing identifier", isEnabled: true)],
        ]
        let encoded = try invalidRows.map { try JSONEncoder().encode($0) }
        let invalidValues: [Any] = ["wrong type", Data("{".utf8)] + encoded
        for bad in invalidValues {
            group.set(bad, forKey: appKey)
            group.synchronize()
            let result = Result { try MenuConfiguration.load() }
            if case .success = result { throw CheckFailure("invalid stored configuration accepted") }
            try check(finder.menu(for: .contextualMenuForContainer) == nil, "invalid settings produced a Finder menu")
        }
        group.set(try JSONEncoder().encode(presets), forKey: appKey)
        group.synchronize()
        try check(try MenuConfiguration.load() == presets, "repaired configuration failed to load")
        try check(finder.menu(for: .contextualMenuForContainer)?.items.count == 1, "repaired settings did not restore the Terminal menu")
        for rows in invalidRows {
            let result = Result { try MenuConfiguration.save(rows) }
            if case .success = result { throw CheckFailure("invalid settings saved") }
            try check(try MenuConfiguration.load() == presets, "failed save replaced a valid app list")
        }
    }

    static func run(_ phase: String, groupID: String, id: String, group: UserDefaults) throws {
        switch phase {
        case "cleanup":
            UserDefaults.standard.removePersistentDomain(forName: id)
            UserDefaults.standard.synchronize()
            group.removePersistentDomain(forName: groupID)
            group.synchronize()
        case "defaults":
            try check(try MenuConfiguration.load() == presets, "wrong initial menu or order")
            try check(L10n.language == .system, "wrong initial language")
        case "empty-domain":
            try check(try MenuConfiguration.load() == presets, "fresh preferences did not return defaults")
            try check(UserDefaults.standard.object(forKey: "finderMenuSnapshot.v1") == nil,
                      "an empty or inaccessible suite was permanently cached as a new installation")
            // Earlier builds saved this placeholder before the suite had values.
            // A fresh host must still discover the legacy settings seeded next.
            UserDefaults.standard.set([String: Any](), forKey: "finderMenuSnapshot.v1")
            UserDefaults.standard.synchronize()
        case "preferences-without-directory":
            // The preferences service remains accessible when a file-system
            // inspection of the shared container would require separate consent.
            let selector = #selector(FileManager.containerURL(forSecurityApplicationGroupIdentifier:))
            let method = class_getInstanceMethod(FileManager.self, selector)!
            var probes = 0
            let unavailable: @convention(block) (FileManager, NSString) -> NSURL? = { _, _ in probes += 1; return nil }
            let replacement = imp_implementationWithBlock(unavailable)
            let original = method_setImplementation(method, replacement)
            defer { method_setImplementation(method, original); imp_removeBlock(replacement) }
            try check(try MenuConfiguration.load() == [custom], "legacy settings were not migrated via preferences")
            try L10n.setLanguage(.english)
            try check(probes == 0 && L10n.language == .english, "reading/writing menu settings browsed the shared container")
        case "preference-write-failure":
            refusedDomain = groupID
            defer { refusedDomain = nil }
            if case .success = Result(catching: { try L10n.setLanguage(.english) }) {
                throw CheckFailure("a refused preferences write was reported as saved")
            }
            try check(L10n.language == .zhHans && (try MenuConfiguration.load()) == [custom],
                      "failed publication discarded the host's previous settings")
        case "configure":
            try MenuConfiguration.save([custom, missing] + presets)
            try L10n.setLanguage(.english)
        case "save-edits":
            try MenuConfiguration.save(edited)
            try L10n.setLanguage(.english)
        case "read-configured":
            try check(try MenuConfiguration.load() == edited, "saved apps, switches or order changed")
            try check(L10n.language == .english, "saved language lost")
        case "remove-disable":
            try MenuConfiguration.save(disabled)
        case "read-disabled":
            try check(try MenuConfiguration.load() == disabled, "removed apps or disabled switches restored")
        case "seed-legacy", "seed-legacy-empty":
            let legacy = phase == "seed-legacy" ? [custom] : []
            group.set(try JSONEncoder().encode(legacy), forKey: appKey)
            group.set("zh-Hans", forKey: languageKey)
            group.synchronize()
        case "read-legacy", "read-legacy-empty":
            let legacy = phase == "read-legacy" ? [custom] : []
            try check(try MenuConfiguration.load() == legacy && L10n.language == .zhHans, "legacy preferences lost")
        case "switch-zh":
            try L10n.setLanguage(.zhHans)
        case "switch-system":
            try L10n.setLanguage(.system)
        case "read-system":
            try check(L10n.language == .system, "system language setting lost on restart")
        case "read-language-en":
            try check(L10n.language == .english, "extension did not receive the published preference")
        case "invalid":
            try checkRejectedSettings(group: group)
        case "menu-en", "menu-zh":
            let chinese = phase == "menu-zh"
            try check(L10n.language == (chinese ? .zhHans : .english), "selected language did not persist")
            let finder = FinderSync()
            let items = finder.menu(for: .contextualMenuForContainer)?.items ?? []
            try check(items.map(\.title) == expectedTitles(chinese: chinese), "incorrect visible items, order or titles")
            for (item, app) in zip(items, [custom, terminal]) {
                guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID),
                      let image = item.image, let reference = NSWorkspace.shared.icon(forFile: appURL.path).copy() as? NSImage else {
                    throw CheckFailure("missing app or menu icon for \(app.name)")
                }
                let expectedSize = NSSize(width: 16, height: 16)
                reference.size = expectedSize
                try check(image.size == expectedSize && image.tiffRepresentation != nil &&
                          image.tiffRepresentation == reference.tiffRepresentation, "incorrect icon for \(app.name)")
            }
        case "prepare-selection", "selection-menu", "selection-disabled", "selection-exclusions",
             "selection-stale", "selection-contexts", "selection-hints", "selection-icons":
            try FinderSelectionTests.run(phase, root: URL(fileURLWithPath: CommandLine.arguments[3], isDirectory: true))
        case "menu-kinds":
            let finder = FinderSync()
            try check(!titles(finder).isEmpty, "configured background menu missing")
            for kind: FIMenuKind in [.contextualMenuForItems, .contextualMenuForSidebar, .toolbarItemMenu] {
                try check(finder.menu(for: kind) == nil, "unexpected menu for kind \(kind.rawValue)")
            }
            group.set(try JSONEncoder().encode(disabled), forKey: appKey)
            group.synchronize()
            try check(finder.menu(for: .contextualMenuForContainer) == nil, "empty background menu remained visible")
        case "menu-tags":
            let finder = FinderSync()
            let first = finder.menu(for: .contextualMenuForContainer)?.items ?? []
            try check(first.map(\.title) == expectedTitles(chinese: false), "unexpected starting menu")
            let tags = first.map(\.tag)
            try check(tags.allSatisfy { $0 > 0 } && Set(tags).count == tags.count, "menu tags collide")
            group.set(try JSONEncoder().encode([terminal, custom]), forKey: appKey)
            group.synchronize()
            let next = finder.menu(for: .contextualMenuForContainer)?.items ?? []
            try check(next.map(\.title) == Array(first.map(\.title).reversed()), "menu order did not update")
            try check(next.map(\.tag) == Array(tags.reversed()), "tag now names a different app")
        default:
            throw CheckFailure("unknown test phase \(phase)")
        }
    }

    static func main() {
        do {
            let args = CommandLine.arguments
            guard args.count == 4, args[1].hasPrefix("group.local.dirtap.MenuTest."),
                  let id = Bundle.main.bundleIdentifier, [args[1] + ".host", args[1] + ".extension"].contains(id),
                  let group = MenuPreferences.shared else { throw CheckFailure("isolated test group is unavailable") }
            _ = NSApplication.shared.setActivationPolicy(.prohibited)
            try run(args[2], groupID: args[1], id: id, group: group)
        } catch {
            fputs("\(error)\n", stderr)
            exit(1)
        }
    }
}
