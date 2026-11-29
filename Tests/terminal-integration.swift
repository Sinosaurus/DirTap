import AppKit
import CoreGraphics
import FinderSync

// Finder supplies these two URLs in its menu callbacks. The probe supplies the
// same context without registering another extension in the user's Finder.
final class FIFinderSyncController {
    private static let controller = FIFinderSyncController()
    static func `default`() -> FIFinderSyncController { controller }
    var directoryURLs: Set<URL> = []
    var selectedFolder: URL?
    func targetedURL() -> URL? { selectedFolder?.deletingLastPathComponent() }
    func selectedItemURLs() -> [URL]? { selectedFolder.map { [$0] } }
}

// The observer runs outside the sandbox. The invocation runs as a separately
// signed app with the Finder extension's App Sandbox restrictions.
@main
enum TerminalIntegration {
    static func main() throws {
        if CommandLine.arguments.count == 2 && CommandLine.arguments[1] == "--window-ids" {
            let pids = NSRunningApplication.runningApplications(withBundleIdentifier: TerminalFolderService.bundleID)
                .map(\.processIdentifier)
            // Terminal also owns offscreen layer-zero surfaces when it starts.
            // Keep all existing IDs for the baseline so bringing an old window
            // into view doesn't count as opening one. Record visibility separately.
            guard let windows = CGWindowListCopyWindowInfo(.optionAll, .zero) as? [[String: Any]] else {
                throw CocoaError(.featureUnsupported)
            }
            var ids: [UInt32] = []
            var visibleIDs: [UInt32] = []
            for window in windows {
                guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, pids.contains(owner),
                      window[kCGWindowLayer as String] as? Int == 0,
                      let id = window[kCGWindowNumber as String] as? UInt32 else { continue }
                ids.append(id)
                if window[kCGWindowIsOnscreen as String] as? Bool == true,
                   let alpha = window[kCGWindowAlpha as String] as? Double, alpha > 0 {
                    visibleIDs.append(id)
                }
            }
            let json = try JSONSerialization.data(withJSONObject: ["pids": pids, "windows": ids, "visibleWindows": visibleIDs])
            FileHandle.standardOutput.write(json)
            return
        }
        guard CommandLine.arguments.count == 3 else { exit(2) }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let mode = CommandLine.arguments[1]
        if mode == "--open" { exit(TerminalFolderService.open(folder) ? 0 : 1) }
        guard mode == "--selected" || mode == "--check-selected" else { exit(2) }
        let controller = FIFinderSyncController.default()
        controller.selectedFolder = folder
        let finder = FinderSync()
        guard try MenuConfiguration.load().filter(\.isEnabled).map(\.bundleID) == [TerminalFolderService.bundleID],
              controller.targetedURL()?.path != folder.path,
              let menu = finder.menu(for: .contextualMenuForItems), menu.items.count == 1,
              let item = menu.items.first, let action = item.action, finder.responds(to: action) else {
            fputs("Expected exactly one actionable Terminal menu item for the selected subfolder.\n", stderr)
            exit(1)
        }
        print("Selection menu: container=\(folder.deletingLastPathComponent().lastPathComponent), selected=\(folder.lastPathComponent)")
        if mode == "--check-selected" { return }
        let sender = NSMenuItem(title: item.title, action: action, keyEquivalent: "")
        sender.tag = item.tag
        _ = finder.perform(action, with: sender)
    }
}
