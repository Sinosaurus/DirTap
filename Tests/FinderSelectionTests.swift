import AppKit
import FinderSync

// These stand-ins belong only to the menu test executable. The production
// extension still builds its NSMenu, handles its selector, resolves the request
// and writes the real service pasteboard.
final class FIFinderSyncController {
    private static let controller = FIFinderSyncController()
    static func `default`() -> FIFinderSyncController { controller }
    var directoryURLs: Set<URL> = []
    var target = FolderRequest.userHome
    var selection: [URL]?
    func targetedURL() -> URL? { target }
    func selectedItemURLs() -> [URL]? { selection }
}

final class NSWorkspace {
    typealias OpenConfiguration = AppKit.NSWorkspace.OpenConfiguration
    static let shared = NSWorkspace()
    var forwarded: [URL] = []
    func open(_ urls: [URL], withApplicationAt app: URL, configuration: OpenConfiguration,
              completionHandler: ((NSRunningApplication?, Error?) -> Void)?) {
        forwarded += urls
        completionHandler?(nil, nil)
    }
    func urlForApplication(withBundleIdentifier bundleID: String) -> URL? {
        AppKit.NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
    func icon(forFile path: String) -> NSImage { AppKit.NSWorkspace.shared.icon(forFile: path) }
}

private var terminalOpenings: [URL] = []

func NSPerformService(_ name: String, _ pasteboard: NSPasteboard?) -> Bool {
    guard name == "New Terminal at Folder", let items = pasteboard?.pasteboardItems, items.count == 1,
          items[0].types == [.fileURL], let raw = items[0].string(forType: .fileURL), let url = URL(string: raw) else {
        return false
    }
    terminalOpenings.append(url)
    return true
}

final class NSAlert {
    var messageText = ""
    var informativeText = ""
    @discardableResult
    func runModal() -> NSApplication.ModalResponse { .OK }
}

private struct SelectionFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

private func require(_ condition: Bool, _ description: String) throws {
    if !condition { throw SelectionFailure(description) }
}

private func choose(_ item: NSMenuItem, on finder: FinderSync) throws {
    guard let action = item.action, finder.responds(to: action) else { throw SelectionFailure("missing Finder action") }
    // Finder reconstitutes NSMenuItem in the extension's process. Only use the
    // tag and selector, so passing this test cannot depend on representedObject.
    let sender = NSMenuItem(title: item.title, action: action, keyEquivalent: "")
    sender.tag = item.tag
    _ = finder.perform(action, with: sender)
}

private func clearDeliveries() {
    terminalOpenings.removeAll()
    NSWorkspace.shared.forwarded.removeAll()
}

struct FinderSelectionTests {
    let finder = FinderSync()
    let context = FIFinderSyncController.default()
    let parent: URL
    let child: URL
    let other: URL
    let file: URL
    let package: URL
    let home: URL

    init(root: URL, home: URL) {
        self.home = home
        parent = root
        child = root.appendingPathComponent("子项目 🔵 %2F & #", isDirectory: true)
        other = root.appendingPathComponent("other", isDirectory: true)
        file = root.appendingPathComponent("file.txt", isDirectory: false)
        package = root.appendingPathComponent("Bundle.app", isDirectory: true)
        context.target = parent
        context.selection = [child]
        clearDeliveries()
    }

    private func prepare() throws {
        for directory in [child, other, package] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data().write(to: file)
        try FileManager.default.createSymbolicLink(at: parent.appendingPathComponent("linked"), withDestinationURL: child)
    }

    private func items(_ kind: FIMenuKind) throws -> [NSMenuItem] {
        let items = finder.menu(for: kind)?.items ?? []
        try require(items.count == 2, "expected custom app and Terminal for context \(kind.rawValue); got \(items.count)")
        return items
    }

    func currentSelection() throws {
        let choices = try items(.contextualMenuForItems)
        let chinese = L10n.language == .zhHans
        try require(choices[0].title.contains("Fixture Finder") && choices[1].title.contains(chinese ? "终端" : "Terminal"),
                    "wrong applications, order or language for the selected folder")
        let containerMenu = try items(.contextualMenuForContainer)
        for (selected, background) in zip(choices, containerMenu) {
            try require(selected.image?.size == NSSize(width: 16, height: 16) &&
                        selected.image?.tiffRepresentation == background.image?.tiffRepresentation, "wrong app icon")
        }
        try choose(choices[0], on: finder)
        try choose(choices[1], on: finder)
        let forwarded = NSWorkspace.shared.forwarded
        let target = forwarded.first.flatMap { FolderRequest.parse($0, home: home) }
        try require(terminalOpenings.map(\.path) == [child.path], "selected Terminal action did not open the exact child once")
        try require(forwarded.count == 1 && target?.bundleID == "com.apple.finder" && target?.directory.path == child.path,
                    "selected custom-app action did not send the exact child once")
    }

    func exclusions() throws {
        let unavailable = parent.appendingPathComponent("missing-folder", isDirectory: true)
        let outside = URL(fileURLWithPath: "/Applications", isDirectory: true)
        let samples: [(String, [URL]?)] = [
            ("no values", nil), ("empty", []), ("file", [file]), ("two folders", [child, other]),
            ("mixed", [child, file]), ("application package", [package]), ("outside home", [outside]),
            ("symbolic link", [parent.appendingPathComponent("linked")]),
            ("missing folder", [unavailable]), ("non-file URL", [URL(string: "https://invalid.example/")!])
        ]
        for (name, selection) in samples {
            context.selection = selection
            try require(finder.menu(for: .contextualMenuForItems) == nil, "unexpected menu for \(name)")
        }
        context.selection = [URL(fileURLWithPath: file.path, isDirectory: true)]
        try require(finder.menu(for: .contextualMenuForItems) == nil, "trailing slash made a file eligible")
        context.selection = [URL(fileURLWithPath: child.path, isDirectory: false)]
        _ = try items(.contextualMenuForItems)
        context.selection = [child]
        try require(finder.menu(for: .contextualMenuForSidebar) == nil && finder.menu(for: .toolbarItemMenu) == nil,
                    "menu appeared in sidebar or toolbar")
        try require(terminalOpenings.isEmpty && NSWorkspace.shared.forwarded.isEmpty, "menu inspection launched an app")
    }

    func staleSelection() throws {
        for invalid: [URL]? in [nil, [], [file], [child, other]] {
            context.selection = [child]
            let item = try items(.contextualMenuForItems)[1]
            context.selection = invalid
            try choose(item, on: finder)
            try require(terminalOpenings.isEmpty && NSWorkspace.shared.forwarded.isEmpty, "stale menu opened a different target")
        }
        context.selection = [child]
        let original = try items(.contextualMenuForItems)[1]
        context.selection = [other]
        _ = try items(.contextualMenuForItems)
        try choose(original, on: finder)
        try require(terminalOpenings.isEmpty || terminalOpenings.map(\.path) == [child.path],
                    "a menu created for the original folder later opened another folder")
        try require(NSWorkspace.shared.forwarded.isEmpty, "old Terminal action was forwarded to host")
        clearDeliveries()
        context.selection = [child]
        let beforeDeletion = try items(.contextualMenuForItems)[1]
        try FileManager.default.removeItem(at: child)
        try choose(beforeDeletion, on: finder)
        try require(terminalOpenings.isEmpty && NSWorkspace.shared.forwarded.isEmpty, "disappeared folder still opened")
        try Data().write(to: URL(fileURLWithPath: child.path, isDirectory: false))
        try choose(beforeDeletion, on: finder)
        try require(terminalOpenings.isEmpty && NSWorkspace.shared.forwarded.isEmpty, "replacing a directory with a file still opened it")
    }

    func separateContexts() throws {
        let background = try items(.contextualMenuForContainer)[1]
        let selected = try items(.contextualMenuForItems)[1]
        try choose(background, on: finder)
        try choose(selected, on: finder)
        try require(terminalOpenings.map(\.path) == [parent.path, child.path] && NSWorkspace.shared.forwarded.isEmpty,
                    "background and selected menu actions interfered: \(terminalOpenings.map(\.path))")
    }

    static func run(_ phase: String, root: URL) throws {
        guard let home = FolderRequest.userHome else { throw SelectionFailure("no home directory") }
        // The read-only samples live in ~/Library/Caches outside the signed
        // extension's sandbox. The test that removes a folder owns its fixture.
        if phase == "selection-stale" {
            let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: scratch) }
            let fixture = FinderSelectionTests(root: scratch, home: home)
            try fixture.prepare()
            try fixture.staleSelection()
            return
        }
        let fixture = FinderSelectionTests(root: root, home: home)
        switch phase {
        case "prepare-selection": try fixture.prepare()
        case "selection-menu": try fixture.currentSelection()
        case "selection-disabled":
            try require(fixture.finder.menu(for: .contextualMenuForItems) == nil, "all apps disabled but selection menu remained")
        case "selection-exclusions": try fixture.exclusions()
        case "selection-contexts": try fixture.separateContexts()
        default: throw SelectionFailure("unknown selection test \(phase)")
        }
    }
}
