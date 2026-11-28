import AppKit

enum TerminalFolderService {
    static let bundleID = "com.apple.Terminal"

    static func open(_ directory: URL, perform: (String, NSPasteboard?) -> Bool = NSPerformService) -> Bool {
        guard directory.isFileURL, directory.path.hasPrefix("/"),
              directory.host == nil || directory.host == "" || directory.host == "localhost" else { return false }
        let item = NSPasteboardItem()
        // Terminal counts a file URL and a plain-text path as separate inputs.
        guard item.setString(directory.absoluteString, forType: .fileURL) else { return false }
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        guard pasteboard.writeObjects([item]) else { return false }
        return perform("New Terminal at Folder", pasteboard)
    }
}
