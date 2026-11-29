import AppKit
import UniformTypeIdentifiers
import SwiftUI

@MainActor private protocol TestHostingView {
    func enablingAccessibility() -> NSView
}

extension NSHostingView: TestHostingView {
    fileprivate func enablingAccessibility() -> NSView {
        NSHostingView<AnyView>(rootView: AnyView(rootView.environment(\.accessibilityEnabled, true)))
    }
}

// Only the picker is substituted. SettingsView creates/configures it as usual,
// and the real add, save, remove and forget actions run in this test process.
final class NSOpenPanel {
    static var selection: URL?
    static var presentations = 0
    var title: String?
    var message: String?
    var prompt: String?
    var directoryURL: URL?
    var allowedContentTypes: [UTType] = []
    var canChooseFiles = true
    var canChooseDirectories = false
    var canCreateDirectories = false
    var url: URL? { Self.selection }
    func runModal() -> NSApplication.ModalResponse {
        Self.presentations += 1
        return url == nil ? .cancel : .OK
    }
}

private struct Failure: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
}

@main @MainActor
struct SettingsActions {
    static func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.12)) }

    static func elements(_ root: NSObject, includingSubviews: Bool = false) -> [NSObject] {
        var result: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func visit(_ item: NSObject) {
            guard seen.insert(ObjectIdentifier(item)).inserted else { return }
            result.append(item)
            // Some SwiftUI accessibility nodes implement the AppKit selectors
            // without formally conforming to NSAccessibilityProtocol.
            let selectors = [#selector(NSAccessibilityProtocol.accessibilityChildren),
                             #selector(NSAccessibilityProtocol.accessibilityVisibleChildren),
                             #selector(NSAccessibilityProtocol.accessibilityChildrenInNavigationOrder),
                             #selector(NSAccessibilityProtocol.accessibilityContents)]
            for selector in selectors where item.responds(to: selector) {
                let children = item.perform(selector)?.takeUnretainedValue() as? [NSObject] ?? []
                children.forEach(visit)
            }
            if includingSubviews {
                if let view = item as? NSView { view.subviews.forEach(visit) }
                if let content = (item as? NSWindow)?.contentView { visit(content) }
            }
        }
        visit(root)
        return result
    }

    static func names(_ element: NSObject) -> [String] {
        let dynamic: AnyObject = element
        return [dynamic.accessibilityLabel?(), dynamic.accessibilityTitle?()].compactMap { $0 }
    }

    static func control(_ name: String, in window: NSWindow) throws -> NSObject {
        let controls = elements(window, includingSubviews: true)
        guard let target = controls.first(where: { names($0).contains(name) && $0.responds(to: #selector(NSAccessibilityProtocol.accessibilityPerformPress)) }) else {
            let labels = controls.compactMap { item in names(item).contains(where: { !$0.isEmpty }) ? "\(type(of: item)): \(names(item))" : nil }
            throw Failure("Missing actionable control \(name); available: \(labels)")
        }
        return target
    }

    static func press(_ name: String, in window: NSWindow) throws {
        let element: AnyObject = try control(name, in: window)
        try check(element.accessibilityPerformPress?() == true, "Press not handled: \(name)")
        settle()
    }

    static func main() {
        do { try run() } catch { fputs("\(error)\n", stderr); exit(1) }
    }

    static func run() throws {
        let args = CommandLine.arguments
        let group = args[3]
        guard let identifier = Bundle.main.bundleIdentifier, identifier == group + ".host",
              group.hasPrefix("group.local.dirtap.SettingsTest."), let shared = MenuPreferences.shared else {
            throw Failure("Expected the disposable test bundle")
        }
        let phase = args[1]
        if !["setup-reopen", "setup-authorized"].contains(phase) {
            shared.removePersistentDomain(forName: group)
            UserDefaults.standard.removePersistentDomain(forName: identifier)
        }
        if phase == "cleanup" { return }
        let folder = URL(fileURLWithPath: args[4], isDirectory: true)
        if phase == "setup-upgrade" {
            let grant = try folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
            UserDefaults.standard.set([grant], forKey: "authorizedFolderBookmarks")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        try L10n.setLanguage(args[2] == "en" ? .english : .zhHans)
        let controller = SettingsWindowController()
        guard let window = controller.window else { throw Failure("Missing settings window") }
        guard let host = window.contentView as? TestHostingView else { throw Failure("Expected a SwiftUI host") }
        window.contentView = host.enablingAccessibility()
        window.setContentSize(NSSize(width: 660, height: 680))
        window.alphaValue = 0.02
        window.ignoresMouseEvents = true
        // Accessibility excludes the scroll view's children outside the display.
        // Keep the transparent probe on-screen and behind the user's windows.
        window.center()
        window.orderBack(nil)
        window.display()
        window.contentView?.layoutSubtreeIfNeeded()
        settle()
        defer { window.orderOut(nil); withExtendedLifetime(controller) {} }

        let initial = MenuConfiguration.presets
        let id = "com.apple.TextEdit"
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
              let bundle = Bundle(url: url) else { throw Failure("TextEdit fixture could not be resolved") }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        let add = L10n.text("settings.add")
        let remove = L10n.text("settings.remove.label", name)
        let toggle = L10n.text("settings.show.label", name)
        if phase.hasPrefix("setup-") {
            try checkSetup(phase, folder: folder, window: window)
            return
        }
        switch phase {
        case "UI-03":
            NSOpenPanel.selection = nil
            try press(add, in: window)
            try check(NSOpenPanel.presentations == 1 && (try MenuConfiguration.load()) == initial,
                      "Cancel changed the menu or bypassed the picker")
            NSOpenPanel.selection = url
            try press(add, in: window)
            let added = try MenuConfiguration.load()
            try check(added == initial + [MenuApplication(bundleID: id, name: name, isEnabled: true)],
                      "Adding the selected app did not persist one enabled entry")
            try press(toggle, in: window)
            try check(try MenuConfiguration.load().last?.isEnabled == false, "Toggling the app did not disable it")
            try press(add, in: window)
            try check(try MenuConfiguration.load() == added, "Repeated selection did not reuse and enable the entry")
            try press(remove, in: window)
            try check(try MenuConfiguration.load() == initial, "Removing the app did not restore the menu")
        case "UI-04":
            try verifyForget(in: window, appID: id)
        case "UI-05":
            NSOpenPanel.selection = url
            try press(add, in: window)
            for label in [L10n.text("settings.language"), add, remove, toggle, L10n.text("settings.authorize"),
                          L10n.text("help.menu")] {
                _ = try control(label, in: window)
                print("AX", label)
            }
        default: throw Failure("Unknown scenario")
        }
    }

    static func checkSetup(_ phase: String, folder: URL, window: NSWindow) throws {
        let authorize = L10n.text("settings.authorize")
        let later = L10n.text("settings.setup.later")
        func hasOffer() -> Bool { (try? control(later, in: window)) != nil }
        func bookmarks() -> [Data] { UserDefaults.standard.array(forKey: "authorizedFolderBookmarks") as? [Data] ?? [] }
        try check(NSOpenPanel.presentations == 0, "Opening settings presented a folder picker without a click")
        _ = try control(authorize, in: window)
        switch phase {
        case "setup-cancel":
            try check(hasOffer(), "First launch did not offer optional folder setup")
            try press(authorize, in: window)
            try check(NSOpenPanel.presentations == 1 && hasOffer() && bookmarks().isEmpty, "Cancel did not leave setup available")
        case "setup-skip":
            try press(later, in: window)
            try check(!hasOffer() && NSOpenPanel.presentations == 0 && bookmarks().isEmpty, "Skip changed folder access")
        case "setup-reopen":
            try check(!hasOffer() && bookmarks().isEmpty, "Skipping setup was forgotten after relaunch")
            try press(authorize, in: window)
            try check(NSOpenPanel.presentations == 1, "Manual setup after skipping is unavailable")
        case "setup-allow":
            try check(hasOffer(), "Expected a fresh start before selecting the parent")
            try press(authorize, in: window)
            try check(hasOffer() && bookmarks().isEmpty, "Cancelling blocked the next attempt")
            NSOpenPanel.selection = folder
            try press(authorize, in: window)
            try check(NSOpenPanel.presentations == 2 && !hasOffer() && bookmarks().count == 1,
                      "Accepting the parent did not save one bookmark and finish setup")
        case "setup-authorized", "setup-upgrade":
            try check(!hasOffer() && bookmarks().count == 1, "The app offered first-time setup with a saved grant")
        default: throw Failure("Unknown setup phase")
        }
        print("PASS", phase)
    }

    static func verifyForget(in window: NSWindow, appID: String) throws {
        let key = "authorizedFolderBookmarks"
        let directory = FileManager.default.temporaryDirectory
        let grant = try directory.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        let defaults = UserDefaults.standard
        defaults.set([grant], forKey: key)
        for action in ["help.cancel", "help.confirm"] {
            try selectForget(in: window)
            guard let sheet = window.attachedSheet ?? NSApp.modalWindow else {
                throw Failure("Forget did not open its confirmation dialog")
            }
            let caption = L10n.text(action)
            guard let button = elements(sheet, includingSubviews: true).compactMap({ $0 as? NSButton }).first(where: { $0.title == caption }) else {
                throw Failure("Missing confirmation button \(caption)")
            }
            button.performClick(nil)
            settle()
            let stored = defaults.array(forKey: key) as? [Data]
            if action == "help.cancel" {
                try check(stored == [grant], "Cancelling Forget removed the grant")
            } else {
                try check(stored == nil, "Confirming Forget retained the grant")
            }
        }
        NSOpenPanel.selection = nil
        var completed = false
        openFolder(directory, with: MenuApplication(bundleID: appID, name: "TextEdit", isEnabled: true)) { completed = true }
        try check(NSOpenPanel.presentations == 1 && completed, "Access after Forget did not ask to choose a folder")
        try check((try? control(L10n.text("settings.setup.later"), in: window)) == nil,
                  "Forgetting access restarted first-time setup")
        try press(L10n.text("settings.authorize"), in: window)
        try check(NSOpenPanel.presentations == 2, "Manual setup after Forget is unavailable")
    }

    final class TrackingMenu: NSObject {
        var menu: NSMenu?

        @objc func began(_ note: Notification) {
            guard let tracking = note.object as? NSMenu else { return }
            menu = tracking
            // Let AppKit populate the real menu, then leave its nested event loop.
            let timer = Timer(timeInterval: 0.1, target: tracking, selector: #selector(NSMenu.cancelTrackingWithoutAnimation),
                              userInfo: nil, repeats: false)
            RunLoop.main.add(timer, forMode: .eventTracking)
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    static func selectForget(in window: NSWindow) throws {
        let title = L10n.text("help.forget")
        guard let popup = elements(window, includingSubviews: true).compactMap({ $0 as? NSPopUpButton }).first(where: { names($0).contains(L10n.text("help.menu")) }),
              let menu = popup.menu else { throw Failure("The help control has no menu") }
        let tracked = TrackingMenu()
        let center = NotificationCenter.default
        center.addObserver(tracked, selector: #selector(TrackingMenu.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        defer { center.removeObserver(tracked) }
        popup.performClick(nil)
        let items = tracked.menu ?? menu
        guard let index = items.items.firstIndex(where: { $0.title == title }) else {
            throw Failure("Missing Forget in help menu: \(items.items.map(\.title))")
        }
        items.performActionForItem(at: index)
        settle()
    }
}
