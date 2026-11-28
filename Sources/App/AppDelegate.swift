import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pending: [(directory: URL, bundleID: String)] = []
    private var busy = false
    private var settings: SettingsWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(rebuildMenu),
                                               name: .pathLanguageChanged, object: nil)
        rebuildMenu()
    }

    @objc private func rebuildMenu() {
        let bar = NSMenu()
        let menu = NSMenu()
        let item = NSMenuItem()
        bar.addItem(item)
        item.submenu = menu
        menu.addItem(withTitle: L10n.text("menu.about", L10n.brand), action: #selector(showAbout), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.text("menu.settings"), action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.text("menu.hide", L10n.brand), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: L10n.text("menu.quit", L10n.brand), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = bar
    }

    @objc private func showAbout() {
        NSApp.orderFrontStandardAboutPanel(options: [.applicationName: L10n.brand])
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let home = FolderRequest.userHome {
            pending += urls.compactMap { FolderRequest.parse($0, home: home) }
        }
        processNext()
    }

    @objc private func showSettings() {
        if settings == nil { settings = SettingsWindowController() }
        settings?.showWindow(nil)
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        showSettings()
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !busy && pending.isEmpty
    }

    private func processNext() {
        guard !busy else { return }
        guard !pending.isEmpty else {
            if settings?.window?.isVisible != true { NSApp.terminate(nil) }
            return
        }
        busy = true
        let request = pending.removeFirst()
        func finish() {
            DispatchQueue.main.async {
                self.busy = false
                self.processNext()
            }
        }
        do {
            let applications = try MenuConfiguration.load()
            guard let target = applications.first(where: { $0.isEnabled && $0.bundleID == request.bundleID }) else {
                finish()
                return
            }
            openFolder(request.directory, with: target, completion: finish)
        } catch {
            let alert = NSAlert()
            alert.messageText = L10n.text("menu.settingsFailed")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: L10n.text("action.ok"))
            alert.runModal()
            finish()
        }
    }
}
