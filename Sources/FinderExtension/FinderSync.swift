import AppKit
import FinderSync
import UniformTypeIdentifiers

final class FinderSync: FIFinderSync {
    // Finder sends the selector and tag back with the click. Never reassign an
    // old tag to a different app or to a different selected directory.
    private struct MenuTags {
        private var apps: [String] = []
        private var first = 1

        mutating func tag(for app: String) -> Int {
            if let index = apps.firstIndex(of: app) { return first + index }
            apps.append(app)
            return first + apps.count - 1
        }

        func app(for tag: Int) -> String? {
            guard tag >= first, apps.indices.contains(tag - first) else { return nil }
            return apps[tag - first]
        }

        mutating func invalidate() {
            first += apps.count
            apps.removeAll(keepingCapacity: true)
        }
    }

    private var backgroundTags = MenuTags()
    private var selectionTags = MenuTags()
    private var menuSelection: URL?
    private var observedDirectories = Set<String>()

    override init() {
        super.init()
        let controller = FIFinderSyncController.default()
        if let home = FolderRequest.userHome {
            controller.directoryURLs = [home]
        } else {
            controller.directoryURLs = []
        }
    }

    override func beginObservingDirectory(at url: URL) {
        observedDirectories.insert(url.path)
    }

    override func endObservingDirectory(at url: URL) {
        observedDirectories.remove(url.path)
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let action: Selector
        switch menuKind {
        case .contextualMenuForContainer:
            action = #selector(openFolder)
        case .contextualMenuForItems:
            let folder = menuDirectory()
            if folder != menuSelection {
                selectionTags.invalidate()
                menuSelection = folder
            }
            guard folder != nil else { return nil }
            action = #selector(openSelectedFolder)
        default:
            return nil
        }

        guard let apps = try? MenuConfiguration.load() else { return nil }
        let menu = NSMenu()
        for app in apps where app.isEnabled {
            guard let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { continue }
            let title = app.bundleID == "com.apple.Terminal"
                ? L10n.text("menu.openTerminal")
                : L10n.text("menu.openFolderWith", app.displayName)
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            // Icon Services can read the application bundle. A custom editor
            // may live on a removable volume or in a protected user folder.
            let path = installed.path
            let standardLocation = path.hasPrefix("/Applications/") || path.hasPrefix("/System/Applications/")
                || path.hasPrefix("/System/Library/CoreServices/")
            let iconSource = standardLocation ? NSWorkspace.shared.icon(forFile: path) : NSWorkspace.shared.icon(for: .application)
            if let icon = iconSource.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            }
            item.tag = menuKind == .contextualMenuForItems
                ? selectionTags.tag(for: app.bundleID) : backgroundTags.tag(for: app.bundleID)
        }
        return menu.items.isEmpty ? nil : menu
    }

    @objc private func openFolder(_ sender: NSMenuItem) {
        guard let app = backgroundTags.app(for: sender.tag),
              let directory = FIFinderSyncController.default().targetedURL() else {
            showFailure(L10n.text("error.noFolder"))
            return
        }
        open(directory, with: app)
    }

    private func selectedItem() -> (original: URL, folder: URL)? {
        guard let urls = FIFinderSyncController.default().selectedItemURLs(), urls.count == 1,
              let url = urls.first, let home = FolderRequest.userHome,
              let request = FolderRequest.url(for: url),
              let folder = FolderRequest.directory(from: request, home: home) else { return nil }
        return (url, folder)
    }

    private func menuDirectory() -> URL? {
        guard let (url, folder) = selectedItem() else { return nil }
        let target = FIFinderSyncController.default().targetedURL()
        guard url.hasDirectoryPath || observedDirectories.contains(url.path)
                || (target?.hasDirectoryPath == true && target?.path == url.path) else { return nil }
        // Consult registered types by suffix. Reading the selected item's
        // resource values here could trigger a privacy prompt on right-click.
        let suffix = url.pathExtension
        if !suffix.isEmpty && UTType.types(tag: suffix, tagClass: .filenameExtension, conformingTo: nil)
            .contains(where: { $0.conforms(to: .package) }) { return nil }
        return folder
    }

    @objc private func openSelectedFolder(_ sender: NSMenuItem) {
        guard let app = selectionTags.app(for: sender.tag),
              let (_, folder) = selectedItem(), folder == menuSelection,
              let type = try? folder.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]),
              type.isDirectory == true, type.isPackage == false, type.isSymbolicLink == false else { return }
        open(folder, with: app)
    }

    private func open(_ directory: URL, with app: String) {
        guard let request = FolderRequest.url(for: directory, bundleID: app),
              let home = FolderRequest.userHome,
              Self.dispatch(request, home: home, openInHost: openInHost) else {
            showFailure(L10n.text("error.noFolder"))
            return
        }
    }

    // Only Finder's menu action takes this shortcut. External URL requests are
    // handled by the host and still require folder authorization.
    static func dispatch(_ request: URL, home: URL,
                         applications: () throws -> [MenuApplication] = MenuConfiguration.load,
                         openTerminal: (URL) -> Bool = { TerminalFolderService.open($0) },
                         openInHost: (URL) -> Void) -> Bool {
        guard let target = FolderRequest.parse(request, home: home) else { return false }
        if target.bundleID == TerminalFolderService.bundleID {
            guard let apps = try? applications(),
                  apps.contains(where: { $0.bundleID == target.bundleID && $0.isEnabled }) else { return true }
            if openTerminal(target.directory) { return true }
        }
        openInHost(request)
        return true
    }

    private func openInHost(_ request: URL) {
        // The extension lives in the containing app's Contents/PlugIns directory.
        let app = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.allowsRunningApplicationSubstitution = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        NSWorkspace.shared.open([request], withApplicationAt: app, configuration: configuration) { _, error in
            if let error {
                DispatchQueue.main.async {
                    self.showFailure(L10n.text("error.openApp", L10n.brand, error.localizedDescription))
                }
            }
        }
    }

    private func showFailure(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L10n.text("error.openFolder")
        alert.informativeText = message
        alert.runModal()
    }
}
