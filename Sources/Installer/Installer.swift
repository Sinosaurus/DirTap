import Foundation

private let appID = "local.mactools.TerminalHere"
private let productFilename = "DirTap.app"
private let legacyFilenames = ["Foldwing.app", "右启.app", "TerminalHere.app"]
let extensionID = "local.mactools.TerminalHere.FinderExtension"
private let finderExtensionPath = "Contents/PlugIns/FinderExtension.appex"

struct InstallError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

@discardableResult
func runTool(_ path: String, _ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    guard process.terminationStatus == 0 else {
        throw InstallError(output.isEmpty ? L10n.text("error.toolStatus", path, process.terminationStatus) : output)
    }
    return output
}

func installDestination(
    system: URL = URL(fileURLWithPath: "/Applications", isDirectory: true),
    personal: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
) -> URL {
    let files = FileManager.default
    for name in [productFilename] + legacyFilenames {
        for folder in [system, personal] {
            let existing = folder.appendingPathComponent(name)
            if files.fileExists(atPath: existing.path), files.isWritableFile(atPath: folder.path),
               Bundle(url: existing)?.bundleIdentifier == appID {
                return existing
            }
        }
    }
    return personal.appendingPathComponent(productFilename)
}

func installPayload(_ archive: URL, at destination: URL) throws {
    let files = FileManager.default
    let folder = destination.deletingLastPathComponent()
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    let stage = folder.appendingPathComponent(".TerminalHere-install-" + UUID().uuidString)
    try files.createDirectory(at: stage, withIntermediateDirectories: false,
                              attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: stage) }

    try runTool("/usr/bin/ditto", ["-x", "-k", archive.path, stage.path])
    let incoming = stage.appendingPathComponent(productFilename)
    try runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", incoming.path])
    guard let payload = Bundle(url: incoming), payload.bundleIdentifier == appID else {
        throw InstallError(L10n.text("error.invalidPayload"))
    }
    // Deep signature verification also succeeds for a signed host that omits its extension.
    guard let newVersion = payload.object(forInfoDictionaryKey: "CFBundleVersion") as? String, !newVersion.isEmpty,
          let plugin = Bundle(url: incoming.appendingPathComponent(finderExtensionPath)),
          plugin.bundleIdentifier == extensionID,
          plugin.object(forInfoDictionaryKey: "CFBundleVersion") as? String == newVersion,
          let declaration = plugin.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
          declaration["NSExtensionPointIdentifier"] as? String == "com.apple.FinderSync",
          declaration["NSExtensionPrincipalClass"] as? String == "TerminalHereFinder.FinderSync",
          let executable = plugin.executableURL, files.isExecutableFile(atPath: executable.path) else {
        throw InstallError(L10n.text("error.invalidFinderExtension"))
    }

    let exists = files.fileExists(atPath: destination.path)
    if exists {
        guard (try destination.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true,
              let installed = Bundle(url: destination), installed.bundleIdentifier == appID else {
            throw InstallError(L10n.text("error.occupiedDestination", destination.path))
        }
        let oldVersion = installed.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        guard oldVersion.compare(newVersion, options: .numeric) != .orderedDescending else {
            throw InstallError(L10n.text("error.newerVersion", destination.path))
        }
        if files.contentsEqual(atPath: incoming.path, andPath: destination.path) { return }
    }

    // Both paths share a volume. An interrupted update leaves a complete app in place.
    let flags = UInt32(exists ? RENAME_SWAP : RENAME_EXCL)
    guard renamex_np(incoming.path, destination.path, flags) == 0 else {
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
}

// Keep the verified installation usable at its old path if the new name is taken.
func updateLegacyFilename(at installed: URL) -> URL {
    guard legacyFilenames.contains(installed.lastPathComponent),
          Bundle(url: installed)?.bundleIdentifier == appID else { return installed }
    let renamed = installed.deletingLastPathComponent().appendingPathComponent(productFilename)
    return renamex_np(installed.path, renamed.path, UInt32(RENAME_EXCL)) == 0 ? renamed : installed
}

func isElectedCopy(_ output: String, extensionURL: URL) -> Bool {
    output.split(separator: "\n").contains { line in
        let fields = line.split(separator: "\t")
        return line.first == "+" && fields.count >= 2 && fields.last == Substring(extensionURL.path)
    }
}

func enableExtension(in app: URL) throws {
    let plugin = app.appendingPathComponent(finderExtensionPath)
    let pluginkit = "/usr/bin/pluginkit"
    let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    try runTool(lsregister, ["-f", app.path])
    try runTool(pluginkit, ["-a", plugin.path])
    try runTool(pluginkit, ["-e", "use", "-i", extensionID])
    let host = app.appendingPathComponent("Contents/MacOS/DirTap")
    for _ in 0..<8 {
        let matches = try runTool(pluginkit, ["-m", "-v", "-i", extensionID])
        if isElectedCopy(matches, extensionURL: plugin),
           try runTool(host.path, ["--extension-status"]).split(separator: "\n").last == "enabled" {
            return
        }
        Thread.sleep(forTimeInterval: 0.4)
    }
    throw InstallError(L10n.text("error.enableExtension", L10n.brand))
}
