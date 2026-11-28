import Foundation

@main
struct InstallerTests {
    static func expectFailure(_ action: () throws -> Void) {
        do { try action() } catch { return }
        fatalError("Expected installation to fail")
    }

    // Only copies in scratch are repackaged and installed. Use a valid ZIP
    // for each case so that extraction failure cannot satisfy the assertion.
    static func checkCandidate(_ label: String, current: URL, scratch: URL,
                               shouldSign: Bool, prepare: (URL) throws -> Void) throws -> Bool {
        let files = FileManager.default
        let fixture = scratch.appendingPathComponent(label)
        let candidate = fixture.appendingPathComponent("payload/DirTap.app")
        let installed = fixture.appendingPathComponent("installed/DirTap.app")
        let archive = fixture.appendingPathComponent("candidate.zip")
        for copy in [candidate, installed] {
            try files.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: current, to: copy)
        }
        try prepare(candidate)
        if shouldSign {
            let plugin = candidate.appendingPathComponent("Contents/PlugIns/FinderExtension.appex")
            if files.fileExists(atPath: plugin.path) {
                try runTool("/usr/bin/codesign", ["--force", "--sign", "-", "--preserve-metadata=entitlements", plugin.path])
            }
            try runTool("/usr/bin/codesign", ["--force", "--sign", "-", candidate.path])
            try runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", candidate.path])
        }
        try runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", candidate.path, archive.path])
        let fresh = fixture.appendingPathComponent("new/DirTap.app")
        var freshRejected = false
        do {
            try installPayload(archive, at: fresh)
            print("FAIL INS-05 · \(label) was accepted on a fresh install")
        } catch {
            freshRejected = !files.fileExists(atPath: fresh.path)
            if !freshRejected { print("FAIL INS-05 · \(label) left a fresh app behind") }
        }
        do {
            try installPayload(archive, at: installed)
            let previousPreserved = files.contentsEqual(atPath: current.path, andPath: installed.path)
            let extensionPresent = files.fileExists(atPath: installed.appendingPathComponent("Contents/PlugIns/FinderExtension.appex").path)
            print("FAIL INS-05 · \(label) was accepted; previous preserved=\(previousPreserved), installed extension present=\(extensionPresent)")
            return false
        } catch {
            guard files.contentsEqual(atPath: current.path, andPath: installed.path) else {
                print("FAIL INS-05 · \(label) altered the previous installation")
                return false
            }
            if freshRejected {
                print("PASS INS-05 · \(label) rejected on fresh install and update, previous installation preserved")
            }
            return freshRejected
        }
    }

    static func main() throws {
        let archive = URL(fileURLWithPath: CommandLine.arguments[1])
        let scratch = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let target = scratch.appendingPathComponent("应用 空间/TerminalHere.app")
        let files = FileManager.default

        try installPayload(archive, at: target)
        try runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path])
        let executable = target.appendingPathComponent("Contents/MacOS/DirTap")
        let node = try files.attributesOfItem(atPath: executable.path)[.systemFileNumber] as! NSNumber
        try installPayload(archive, at: target)
        let repeatedNode = try files.attributesOfItem(atPath: executable.path)[.systemFileNumber] as! NSNumber
        precondition(node == repeatedNode, "Reinstallation replaced identical files")

        let icon = target.appendingPathComponent("Contents/Resources/AppIcon.icns")
        let originalIcon = try Data(contentsOf: icon)
        try Data("obsolete local icon".utf8).write(to: icon)
        try installPayload(archive, at: target)
        let repairedIcon = try Data(contentsOf: icon)
        precondition(repairedIcon == originalIcon, "Same-build reinstall did not restore the icon")
        try runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", target.path])
        print("PASS INS-01/02 · fresh install, identical reinstall and same-build repair")

        let old = scratch.appendingPathComponent("升级/TerminalHere.app")
        let foreign = scratch.appendingPathComponent("同名应用/TerminalHere.app")
        for app in [old, foreign] {
            try files.createDirectory(at: app.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: target, to: app)
        }
        let info = "Contents/Info.plist"
        try runTool("/usr/bin/plutil", ["-replace", "CFBundleVersion", "-string", "0", old.appendingPathComponent(info).path])
        try installPayload(archive, at: old)
        precondition(files.contentsEqual(atPath: old.path, andPath: target.path), "Upgrade did not restore current payload")

        let foreignInfo = foreign.appendingPathComponent(info)
        try runTool("/usr/bin/plutil", ["-replace", "CFBundleIdentifier", "-string", "test.unrelated", foreignInfo.path])
        let initialInfo = try Data(contentsOf: foreignInfo)
        expectFailure { try installPayload(archive, at: foreign) }
        let finalInfo = try Data(contentsOf: foreignInfo)
        precondition(finalInfo == initialInfo, "Unrelated app was modified")

        let newer = scratch.appendingPathComponent("较新版本/Foldwing.app")
        try files.createDirectory(at: newer.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.copyItem(at: target, to: newer)
        let newerInfo = newer.appendingPathComponent(info)
        try runTool("/usr/bin/plutil", ["-replace", "CFBundleVersion", "-string", "99", newerInfo.path])
        let protectedInfo = try Data(contentsOf: newerInfo)
        expectFailure { try installPayload(archive, at: newer) }
        let remainingInfo = try Data(contentsOf: newerInfo)
        precondition(remainingInfo == protectedInfo, "A newer installation was downgraded")

        let corrupt = scratch.appendingPathComponent("损坏.zip")
        try Data("invalid archive".utf8).write(to: corrupt)
        expectFailure { try installPayload(corrupt, at: target) }
        precondition(files.contentsEqual(atPath: old.path, andPath: target.path), "Corrupt update altered installation")

        let plugin = target.appendingPathComponent("Contents/PlugIns/FinderExtension.appex")
        let sibling = old.appendingPathComponent("Contents/PlugIns/FinderExtension.appex")
        let match = "\(extensionID)(1.0)\tUUID\tdate\t"
        let otherOnly = "+    \(match)\(sibling.path)\n     \(match)\(plugin.path)"
        precondition(!isElectedCopy(otherOnly, extensionURL: plugin), "Matched another installed copy")
        precondition(!isElectedCopy("-    \(match)\(plugin.path)", extensionURL: plugin))
        precondition(isElectedCopy("\(otherOnly)\n+    \(match)\(plugin.path)", extensionURL: plugin))

        let collision = target.deletingLastPathComponent().appendingPathComponent("DirTap.app")
        try files.createDirectory(at: collision, withIntermediateDirectories: false)
        precondition(updateLegacyFilename(at: target) == target)
        precondition(updateLegacyFilename(at: foreign) == foreign)
        let renamed = updateLegacyFilename(at: old)
        precondition(renamed.lastPathComponent == "DirTap.app" && !files.fileExists(atPath: old.path))
        try runTool("/usr/bin/codesign", ["--verify", "--deep", "--strict", renamed.path])

        let personal = scratch.appendingPathComponent("个人应用程序", isDirectory: true)
        for name in ["Foldwing.app", "右启.app", "TerminalHere.app"] {
            let system = scratch.appendingPathComponent("测试-" + name, isDirectory: true)
            try files.createDirectory(at: system, withIntermediateDirectories: false)
            precondition(installDestination(system: system, personal: personal).path
                         == personal.appendingPathComponent("DirTap.app").path)
            let legacy = system.appendingPathComponent(name)
            try files.copyItem(at: renamed, to: legacy)
            precondition(installDestination(system: system, personal: personal).path == legacy.path)
            let upgraded = updateLegacyFilename(at: legacy)
            precondition(upgraded.lastPathComponent == "DirTap.app" && !files.fileExists(atPath: legacy.path))
            precondition(installDestination(system: system, personal: personal).path == upgraded.path)
        }
        try files.createDirectory(at: personal, withIntermediateDirectories: false)
        let existingDirTap = personal.appendingPathComponent("DirTap.app")
        try files.copyItem(at: renamed, to: existingDirTap)
        precondition(installDestination(system: target.deletingLastPathComponent(), personal: personal).path
                     == existingDirTap.path, "A legacy copy masked the current installation")

        print("PASS INS-03/04/05/06 · upgrade, downgrade protection, name conflict, corrupt ZIP, migration and extension path")
        let invalidSignature = try checkCandidate("modified signed resource", current: target, scratch: scratch,
                                                 shouldSign: false) { candidate in
            try Data("incomplete resource".utf8).write(to: candidate.appendingPathComponent("Contents/Resources/AppIcon.icns"))
        }
        let wrongProduct = try checkCandidate("wrong product", current: target, scratch: scratch,
                                             shouldSign: true) { candidate in
            try runTool("/usr/bin/plutil", ["-replace", "CFBundleIdentifier", "-string", "test.fixture.OtherProduct",
                                             candidate.appendingPathComponent(info).path])
        }
        let missingExtension = try checkCandidate("Finder extension omitted", current: target, scratch: scratch,
                                                 shouldSign: true) { candidate in
            try files.removeItem(at: candidate.appendingPathComponent("Contents/PlugIns/FinderExtension.appex"))
        }
        var allRejected = invalidSignature && wrongProduct && missingExtension
        for (label, key, replacement) in [
            ("wrong Finder extension identifier", "CFBundleIdentifier", "test.fixture.OtherExtension"),
            ("wrong extension point", "NSExtension.NSExtensionPointIdentifier", "test.fixture.OtherExtensionPoint"),
            ("missing Finder principal class", "NSExtension.NSExtensionPrincipalClass", ""),
            ("wrong Finder principal class", "NSExtension.NSExtensionPrincipalClass", "Unrelated.Action"),
            ("mismatched extension build", "CFBundleVersion", "0")
        ] {
            let rejected = try checkCandidate(label, current: target, scratch: scratch, shouldSign: true) { candidate in
                let plist = candidate.appendingPathComponent("Contents/PlugIns/FinderExtension.appex/Contents/Info.plist")
                try runTool("/usr/bin/plutil", ["-replace", key, "-string", replacement, plist.path])
            }
            allRejected = allRejected && rejected
        }
        if !allRejected { exit(1) }
    }
}
