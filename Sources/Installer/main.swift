import AppKit

let application = NSApplication.shared
application.setActivationPolicy(.regular)
application.activate()

var destination = installDestination()
let alert = NSAlert()
var openInstalledApp = false

do {
    guard let archive = Bundle.main.url(forResource: "DirTap", withExtension: "zip") else {
        throw InstallError(L10n.text("error.missingPayload"))
    }
    try installPayload(archive, at: destination)
    destination = updateLegacyFilename(at: destination)
    do {
        try enableExtension(in: destination)
        alert.messageText = L10n.text("install.enabledTitle", L10n.brand)
        alert.informativeText = L10n.text("install.enabledDetail")
    } catch {
        alert.messageText = L10n.text("install.pendingTitle", L10n.brand)
        alert.informativeText = L10n.text("install.pendingDetail", error.localizedDescription, L10n.brand)
    }
    alert.addButton(withTitle: L10n.text("install.openSettings", L10n.brand))
    openInstalledApp = true
} catch {
    alert.alertStyle = .warning
    alert.messageText = L10n.text("install.failedTitle")
    alert.informativeText = error.localizedDescription
}

alert.addButton(withTitle: L10n.text("action.close"))
if alert.runModal() == .alertFirstButtonReturn && openInstalledApp {
    do {
        try runTool("/usr/bin/open", [destination.path])
    } catch {
        let fallback = NSAlert()
        fallback.messageText = L10n.text("install.openManually", L10n.brand)
        fallback.informativeText = destination.path
        fallback.runModal()
    }
}
