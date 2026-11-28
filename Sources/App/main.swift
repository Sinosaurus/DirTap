import AppKit
import Darwin
import FinderSync

if CommandLine.arguments.contains("--extension-status") {
    print(FIFinderSyncController.isExtensionEnabled ? "enabled" : "disabled")
    exit(0)
}
if CommandLine.arguments.contains("--extension-settings") {
    FIFinderSyncController.showExtensionManagementInterface()
    exit(0)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
