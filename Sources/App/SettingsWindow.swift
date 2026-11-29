import AppKit
import FinderSync
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SettingsWindowController: NSWindowController {
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 590, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = L10n.text("settings.title", L10n.brand)
        window.contentView = NSHostingView(rootView: SettingsView().frame(minWidth: 320, minHeight: 280))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        NotificationCenter.default.addObserver(self, selector: #selector(updateTitle),
                                               name: .pathLanguageChanged, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func updateTitle() {
        window?.title = L10n.text("settings.title", L10n.brand)
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
        NSApp.activate()
    }
}

private struct SettingsView: View {
    @State private var applications: [MenuApplication] = []
    @State private var extensionEnabled = false
    @State private var loadFailed = false
    @State private var message: String?
    @State private var unverifiedAppName: String?
    @State private var didSave = false
    @State private var language = L10n.language
    @State private var confirmForget = false
    @State private var lastAuthorizedFolder: String?
    @AppStorage("completedFolderSetup.v1") private var completedFolderSetup = false
    @State private var hasFolderAccess = hasSavedFolderAccess()

    private var showsFolderSetup: Bool { !completedFolderSetup && !hasFolderAccess }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 340
            let inset: CGFloat = compact ? 12 : 24
            VStack(alignment: .leading, spacing: 0) {
                if geometry.size.height >= 310 {
                    ScrollView { mainContent(compact: compact, inset: inset) }
                    Divider()
                    footer.padding(.horizontal, inset + 2)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            mainContent(compact: compact, inset: inset)
                            Divider()
                            footer.padding(.horizontal, inset + 2)
                        }
                    }
                }
            }
        }
        .environment(\.locale, language == .system ? Locale.autoupdatingCurrent :
                     Locale(identifier: language == .english ? "en" : "zh-Hans"))
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: .pathLanguageChanged)) { _ in
            language = L10n.language
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .alert(L10n.text("settings.title", L10n.brand), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L10n.text("action.ok"), role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func mainContent(compact: Bool, inset: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(compact: compact)
                .padding(.horizontal, inset)
            if showsFolderSetup {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.text("settings.setup.title")).font(.headline).accessibilityAddTraits(.isHeader)
                    Text(L10n.text("settings.setup.detail")).font(.callout)
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        authorizeButton.buttonStyle(.borderedProminent)
                        Button(L10n.text("settings.setup.later")) { completedFolderSetup = true }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, inset).padding(.bottom, 16)
            }
            listHeading
                .padding(.horizontal, inset + 2)
            appList(compact: compact)
                .padding(.horizontal, inset)
                .padding(.bottom, 14)
            if !showsFolderSetup {
                VStack(alignment: .leading, spacing: 5) {
                    authorizeButton
                    Text(lastAuthorizedFolder.map { L10n.text("settings.authorizedFolder", $0) }
                         ?? L10n.text(hasFolderAccess ? "settings.authorizeSaved" : "settings.authorizeHint"))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, inset + 2).padding(.bottom, 16)
            }
        }
    }

    private var authorizeButton: some View {
        Button(L10n.text("settings.authorize"), systemImage: "folder.badge.plus") {
            if let folder = authorizeFolderForReuse() {
                lastAuthorizedFolder = folder.lastPathComponent
                hasFolderAccess = true
                completedFolderSetup = true
            }
        }
    }

    private func header(compact: Bool) -> some View {
        HStack(alignment: .center, spacing: 14) {
            if !compact {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().interpolation(.high)
                    .frame(width: 62, height: 62)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                SettingsBar {
                    Text(L10n.brand).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                } trailing: {
                    HStack {
                        Image(systemName: "globe").foregroundStyle(.secondary).accessibilityHidden(true)
                        Picker(L10n.text("settings.language"), selection: Binding(
                            get: { language }, set: { choice in
                                do { try L10n.setLanguage(choice) }
                                catch { message = error.localizedDescription }
                            }
                        )) {
                            Text(L10n.text("settings.language.system")).tag(L10n.Language.system)
                            Text(verbatim: "简体中文").tag(L10n.Language.zhHans)
                            Text(verbatim: "English").tag(L10n.Language.english)
                        }
                        .pickerStyle(.menu).labelsHidden().fixedSize()
                        .help(L10n.text("settings.language"))
                    }
                }
                Text(L10n.text("settings.description"))
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 22).padding(.bottom, 23)
    }

    private var listHeading: some View {
        SettingsBar {
            HStack {
                Text(L10n.text("settings.appList")).font(.headline).accessibilityAddTraits(.isHeader)
                if didSave {
                    Text(L10n.text("settings.saved")).font(.caption).foregroundStyle(.secondary)
                }
            }
        } trailing: {
            Button(L10n.text("settings.add"), systemImage: "plus", action: addApplications)
                .keyboardShortcut("o", modifiers: .command)
                .disabled(loadFailed)
        }
        .padding(.bottom, 9)
    }

    private func appList(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if loadFailed {
                    Label(L10n.text("settings.loadFailure"), systemImage: "exclamationmark.triangle")
                    Button(L10n.text("settings.reload"), action: refresh)
                } else if applications.isEmpty {
                    Text(L10n.text("settings.noApps")).foregroundStyle(.secondary)
                } else {
                    ForEach(applications) { app in
                        if app.id != applications.first?.id { Divider().padding(.leading, compact ? 15 : 61) }
                        appRow(app, compact: compact)
                    }
                }
            }
            .padding(applications.isEmpty ? 14 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.10)))

            if !applications.isEmpty && !applications.contains(where: \.isEnabled) {
                listNote(L10n.text("settings.noneEnabled", L10n.brand))
            } else if let unverifiedAppName {
                listNote(L10n.text("settings.compatibility", unverifiedAppName))
            }
        }
    }

    private func listNote(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 5)
    }

    private var footer: some View {
        SettingsBar {
            HStack(spacing: 9) {
                Image(systemName: extensionEnabled ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(extensionEnabled ? Color.green : Color.orange)
                    .font(.title3).accessibilityHidden(true)
                Text(L10n.text(extensionEnabled ? "settings.extensionOn" : "settings.extensionOff"))
                    .font(.body.weight(.medium))
            }
        } trailing: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { footerButtons }
                VStack(alignment: .leading, spacing: 8) { footerButtons }
            }
        }
        .padding(.vertical, 15)
        .alert(L10n.text("help.forgetTitle"), isPresented: $confirmForget) {
            Button(L10n.text("help.cancel"), role: .cancel) {}
            Button(L10n.text("help.confirm"), role: .destructive) {
                forgetFolderAccess()
                lastAuthorizedFolder = nil
                hasFolderAccess = false
                completedFolderSetup = true
            }
        } message: { Text(L10n.text("help.forgetMessage")) }
    }

    @ViewBuilder private var footerButtons: some View {
        Button(L10n.text(extensionEnabled ? "settings.manageExtension" : "settings.enableExtension")) {
            FIFinderSyncController.showExtensionManagementInterface()
        }
        Menu(L10n.text("help.menu")) {
            Button(L10n.text("help.privacy")) { openHelpPage("Privacy") }
            Button(L10n.text("help.support")) { openHelpPage("Support") }
            Divider()
            Button(L10n.text("help.forget")) { confirmForget = true }
        }
        .fixedSize()
    }

    private func appRow(_ app: MenuApplication, compact: Bool) -> some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
        let icon = url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .application)
        let preset = MenuConfiguration.presets.contains { $0.bundleID == app.bundleID }
        return HStack(spacing: 12) {
            if !compact {
                Image(nsImage: icon)
                    .resizable().interpolation(.high).frame(width: 34, height: 34).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: app.displayName).font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: url?.path ?? L10n.text("settings.appNotFound"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if !preset {
                Button {
                    save(applications.filter { $0.bundleID != app.bundleID })
                } label: {
                    Image(systemName: "minus.circle").padding(3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.text("settings.remove.label", app.displayName))
                .help(L10n.text("settings.remove.help", app.displayName))
            }
            Toggle(L10n.text("settings.show.label", app.displayName), isOn: Binding(get: { app.isEnabled }, set: { value in
                var updated = applications
                guard let index = updated.firstIndex(where: { $0.bundleID == app.bundleID }) else { return }
                updated[index].isEnabled = value
                save(updated)
            }))
            .labelsHidden().toggleStyle(.switch)
            .disabled(url == nil && !app.isEnabled)
        }
        .padding(.horizontal, 15).padding(.vertical, 10)
        .help(url?.path ?? L10n.text("settings.installFirst"))
    }

    private func openHelpPage(_ page: String) {
        let preferred = Bundle.main.preferredLocalizations.first ?? "en"
        let locale = language == .system ? (preferred.hasPrefix("zh") ? "zh-Hans" : "en") : language.rawValue
        if let address = Bundle.main.object(forInfoDictionaryKey: "DirTapWebsiteRoot") as? String,
           let root = URL(string: address), root.scheme == "https", root.host != nil,
           NSWorkspace.shared.open(root.appendingPathComponent(locale).appendingPathComponent(page + ".html")) {
            return
        }
        if let url = Bundle.main.url(forResource: page, withExtension: "html", subdirectory: nil, localization: locale),
           NSWorkspace.shared.open(url) { return }
        message = L10n.text("help.pageError")
    }

    private func refresh() {
        language = L10n.language
        extensionEnabled = FIFinderSyncController.isExtensionEnabled
        hasFolderAccess = hasSavedFolderAccess()
        if hasFolderAccess { completedFolderSetup = true }
        do {
            applications = try MenuConfiguration.load()
            loadFailed = false
        } catch {
            loadFailed = true
            message = error.localizedDescription
        }
    }

    private func save(_ updated: [MenuApplication]) {
        do {
            try MenuConfiguration.save(updated)
            applications = updated
            unverifiedAppName = nil
            didSave = true
        } catch {
            didSave = false
            message = error.localizedDescription
        }
    }

    private func addApplications() {
        let panel = NSOpenPanel()
        panel.title = L10n.text("settings.picker.title")
        panel.message = L10n.text("settings.picker.message")
        panel.prompt = L10n.text("action.add")
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL",
              id != Bundle.main.bundleIdentifier else {
            message = L10n.text("settings.cannotAdd", url.lastPathComponent)
            return
        }
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil else {
            message = L10n.text("settings.unregistered", url.lastPathComponent)
            return
        }
        var updated = applications
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        if let index = updated.firstIndex(where: { $0.bundleID == id }) {
            updated[index].isEnabled = true
        } else {
            updated.append(MenuApplication(bundleID: id, name: name, isEnabled: true))
        }
        save(updated)
        let known = MenuConfiguration.presets.contains { $0.bundleID == id }
        let directory = FileManager.default.temporaryDirectory
        if message == nil && !known && !NSWorkspace.shared.urlsForApplications(toOpen: directory)
            .contains(where: { Bundle(url: $0)?.bundleIdentifier == id }) {
            unverifiedAppName = name
        }
    }
}

private struct SettingsBar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                leading
                Spacer(minLength: 10)
                trailing
            }
            VStack(alignment: .leading, spacing: 8) {
                leading
                trailing
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
