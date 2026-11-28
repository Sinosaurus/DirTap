import AppKit

// These module-local substitutes affect the test executable only. Production
// AppDelegate and FolderAccess still run their normal queue and permission code.
final class SettingsWindowController {
    struct TestWindow { let isVisible = true }
    let window: TestWindow? = TestWindow()
    func showWindow(_ sender: Any?) {}
}

final class NSOpenPanel {
    static var choose: (NSOpenPanel) -> NSApplication.ModalResponse = { _ in .cancel }
    var url: URL?
    var title = "", message = "", prompt = ""
    var canChooseFiles = true, canChooseDirectories = false, canCreateDirectories = false
    var directoryURL: URL?
    func runModal() -> NSApplication.ModalResponse { Self.choose(self) }
}

final class NSAlert {
    static var shown: [(String, String)] = []
    var messageText = "", informativeText = ""
    func addButton(withTitle: String) {}
    func runModal() { Self.shown.append((messageText, informativeText)) }
}

final class NSWorkspace {
    final class OpenConfiguration { var promptsUserIfNeeded = true }
    static let shared = NSWorkspace()
    var available = true
    var lookups: [String] = []
    var opens: [URL] = []
    var callbacks: [(NSRunningApplication?, Error?) -> Void] = []

    func urlForApplication(withBundleIdentifier id: String) -> URL? {
        lookups.append(id)
        return available ? URL(fileURLWithPath: "/Applications/QA-Only-Editor.app", isDirectory: true) : nil
    }

    func open(_ urls: [URL], withApplicationAt application: URL, configuration: OpenConfiguration,
              completionHandler: @escaping (NSRunningApplication?, Error?) -> Void) {
        opens.append(contentsOf: urls)
        callbacks.append(completionHandler)
    }
}

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

@main
struct HostRequestTests {
    static let editor = MenuApplication(bundleID: "local.dirtap.qa.editor", name: "QA Editor", isEnabled: true)

    static func check(_ condition: Bool, _ reason: String) throws {
        if !condition { throw Failure(reason) }
    }

    static func config(_ rows: [MenuApplication]) throws {
        setSnapshot(try JSONEncoder().encode(rows))
    }

    static func setSnapshot(_ value: Data) {
        UserDefaults.standard.setVolatileDomain(["finderMenuSnapshot.v1": [
            "menuApplications.v1": value, "interfaceLanguage.v1": "en",
        ]], forName: UserDefaults.argumentDomain)
    }

    @MainActor
    static func awaitUntil(_ message: String, _ condition: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline && !condition() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        try check(condition(), message)
    }

    @MainActor
    static func run(_ caseID: String, _ root: URL) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let delegate = AppDelegate()
        // Keep only the virtual settings window visible so processNext does not
        // quit the isolated probe before the final assertions run.
        _ = delegate.applicationOpenUntitledFile(app)
        let first = root.appendingPathComponent("first", isDirectory: true)
        let next = root.appendingPathComponent("next", isDirectory: true)
        let firstRequest = FolderRequest.url(for: first, bundleID: editor.bundleID)!
        let nextRequest = FolderRequest.url(for: next, bundleID: editor.bundleID)!
        let launcher = NSWorkspace.shared
        var panels: [URL] = []
        func waitForIdle() throws {
            try awaitUntil("host stayed busy") { delegate.applicationShouldTerminateAfterLastWindowClosed(app) }
        }

        try config([editor])
        NSOpenPanel.choose = { panel in
            if let location = panel.directoryURL { panels.append(location) }
            return .cancel
        }
        switch caseID {
        case "HOST-02":
            NSOpenPanel.choose = { panel in
                guard let location = panel.directoryURL else { return .cancel }
                panels.append(location)
                if panels.count == 1 {
                    delegate.application(app, open: [nextRequest])
                    return .cancel
                }
                panel.url = location
                return .OK
            }
            delegate.application(app, open: [firstRequest])
            try check(panels == [first] && launcher.opens.isEmpty, "queued request ran during the first picker")
            try awaitUntil("second request did not open after cancelling the first") { !launcher.callbacks.isEmpty }
            try check(panels == [first, next] && launcher.opens == [next], "wrong picker or folder open count/order")
            try check(launcher.lookups == [editor.bundleID, editor.bundleID] && launcher.callbacks.count == 1,
                      "unexpected target or duplicate asynchronous launch")
            try check(!delegate.applicationShouldTerminateAfterLastWindowClosed(app), "host became idle prematurely")
            launcher.callbacks.removeFirst()(nil, nil)
            try waitForIdle()
            try check(launcher.opens == [next] && launcher.callbacks.isEmpty, "duplicate launch on completion")
        case "ROUTE-02":
            var disabled = editor
            disabled.isEnabled = false
            for rows in [[disabled], []] {
                try config(rows)
                delegate.application(app, open: [firstRequest, nextRequest])
                try waitForIdle()
            }
            setSnapshot(Data("{".utf8))
            delegate.application(app, open: [firstRequest])
            try waitForIdle()
            try check(launcher.lookups.isEmpty && launcher.opens.isEmpty && panels.isEmpty, "blocked request reached a picker or launcher")
            try check(NSAlert.shown.count == 1 && NSAlert.shown[0].0 == L10n.text("menu.settingsFailed"),
                      "configuration read failure did not raise one settings error")
        case "HOST-03":
            launcher.available = false
            delegate.application(app, open: [firstRequest])
            try waitForIdle()
            try check(launcher.lookups == [editor.bundleID] && launcher.opens.isEmpty && panels.isEmpty, "missing app redirected or prompted")
            try check(NSAlert.shown.count == 1 && NSAlert.shown[0].0 == L10n.text("folder.appMissing", editor.displayName)
                      && NSAlert.shown[0].0.contains(editor.displayName) && !NSAlert.shown[0].1.isEmpty,
                      "missing target was not identified in the alert")
        default:
            throw Failure("unknown host test")
        }
    }

    @MainActor
    static func main() {
        do {
            guard CommandLine.arguments.count == 3, let id = Bundle.main.bundleIdentifier,
                  id.hasPrefix("local.dirtap.HostTest.") else { throw Failure("expected isolated test bundle") }
            defer {
                UserDefaults.standard.removeVolatileDomain(forName: UserDefaults.argumentDomain)
                UserDefaults.standard.removePersistentDomain(forName: id)
                UserDefaults.standard.synchronize()
            }
            try run(CommandLine.arguments[1], URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true))
        } catch {
            fputs("\(error)\n", stderr)
            exit(1)
        }
    }
}
