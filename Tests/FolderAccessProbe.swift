import AppKit

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure(message) }
}

// Records only URLs explicitly delivered to this temporary fixture. No window,
// folder enumeration, or third-party app is involved.
private final class Receiver: NSObject, NSApplicationDelegate {
    private var received = 0
    private let outputDirectory = URL(fileURLWithPath: Bundle.main.object(forInfoDictionaryKey: "QAOutputDirectory") as! String, isDirectory: true)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let marker = outputDirectory.appendingPathComponent("receiver.ready")
        FileManager.default.createFile(atPath: marker.path, contents: nil)
        // Ensure the fixture also exits if the second handoff never arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 18) { NSApp.terminate(nil) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        do {
            let receipt = outputDirectory.appendingPathComponent("received.jsonl")
            let output = try FileHandle(forWritingTo: receipt)
            defer { try? output.close() }
            try output.seekToEnd()
            try output.write(contentsOf: JSONEncoder().encode(urls.map(\.path)) + Data([10]))
        } catch {
            fputs("Cannot record the test folder: \(error)\n", stderr)
            exit(1)
        }
        received += urls.count
        if received >= 2 { application.terminate(nil) }
    }
}

@main
struct FolderAccessProbe {
    static func main() {
        do { try run() }
        catch { fputs("\(error)\n", stderr); exit(1) }
    }

    private static func run() throws {
        let mode = CommandLine.arguments.dropFirst().first ?? ""
        if mode == "--observe" {
            let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
            var result: [String: [String: [Int]]] = [:]
            for bundleID in ["com.microsoft.VSCode", "com.googlecode.iterm2", "com.apple.Terminal"] {
                let pids = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).map { Int($0.processIdentifier) }
                let identifiers = windows.compactMap { row -> Int? in
                    guard let pid = row[kCGWindowOwnerPID as String] as? Int, pids.contains(pid),
                          row[kCGWindowLayer as String] as? Int == 0 else { return nil }
                    return row[kCGWindowNumber as String] as? Int
                }
                result[bundleID] = ["pids": pids, "windows": identifiers]
            }
            print(String(decoding: try JSONEncoder().encode(result), as: UTF8.self))
            return
        }
        guard let id = Bundle.main.bundleIdentifier, id.hasPrefix("local.dirtap.qa.FolderAccess.") else {
            throw Failure("Run this program inside its isolated test bundle")
        }
        if id.hasSuffix(".receiver") {
            let app = NSApplication.shared
            let receiver = Receiver()
            app.setActivationPolicy(.prohibited)
            app.delegate = receiver
            withExtendedLifetime(receiver) { app.run() }
            return
        }

        let defaults = UserDefaults.standard
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let root = scratch.appendingPathComponent("Projects", isDirectory: true)
        let first = root.appendingPathComponent("工程 一", isDirectory: true)
        let second = root.appendingPathComponent("工程 #2", isDirectory: true)
        let outside = scratch.appendingPathComponent("Projects Copy", isDirectory: true)
        let file = root.appendingPathComponent("note.txt")
        let link = root.appendingPathComponent("external", isDirectory: true)
        let key = "authorizedFolderBookmarks"
        let unrelated = "qa.keepPreference"

        switch mode {
        case "prepare":
            for folder in [first, second, outside] {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try Data().write(to: file)
            try files.createSymbolicLink(at: link, withDestinationURL: outside)
            // Seed the state a confirmed folder picker would have written. The
            // data is an actual app-scoped read-only bookmark, not a path stub.
            let bookmark = try root.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
            defaults.set([Data("unreadable old entry".utf8), bookmark], forKey: key)
            defaults.set(true, forKey: unrelated)
            try check(defaults.synchronize(), "Could not persist the isolated test preferences")
            print(try String(decoding: JSONEncoder().encode([first, second].map { $0.resolvingSymlinksInPath().path }), as: UTF8.self))
        case "verify":
            let records = defaults.array(forKey: key) as? [Data] ?? []
            try check(records.count == 2, "ACC-03: a fresh process did not recover the saved records")
            var stale = false
            let saved = try URL(resolvingBookmarkData: records[1], options: [.withSecurityScope, .withoutUI],
                                relativeTo: nil, bookmarkDataIsStale: &stale)
            try check(!stale && saved.startAccessingSecurityScopedResource(), "ACC-03: stored parent scope is unavailable")
            defer { saved.stopAccessingSecurityScopedResource() }
            for folder in [root, first, second] {
                let selected = try authorizedDirectory(folder, within: saved)
                try check(selected.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path,
                          "ACC-01: wrong directory for the reused parent grant")
            }
            try check((try? authorizedDirectory(outside, within: saved)) == nil, "ACC-01: unrelated sibling accepted")
            for invalid in [file, link, root.appendingPathComponent("missing")] {
                try check((try? authorizedDirectory(invalid, within: saved)) == nil, "ACC-02: invalid directory accepted")
            }
            print("PASS ACC-01 parent and both children; same-prefix sibling rejected")
            print("PASS ACC-02 missing directory, regular file and out-of-scope link rejected")
            print("PASS ACC-03 real read-only bookmark resolved after process restart")
        case "open-first", "open-second", "open-iterm", "open-code":
            let receiverID: String
            switch mode {
            case "open-iterm": receiverID = "com.googlecode.iterm2"
            case "open-code": receiverID = "com.microsoft.VSCode"
            default:
                guard CommandLine.arguments.dropFirst(2).first == id + ".receiver" else {
                    throw Failure("ACC-05: receiver fixture ID did not match the sender")
                }
                receiverID = id + ".receiver"
            }
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: receiverID) != nil else {
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: receiverID).count
                throw Failure("Launch Services did not resolve \(receiverID) (running instances: \(running))")
            }
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            // Catch a regression that would trigger an interactive prompt.
            // Never confirm a picker or change a macOS permission.
            let dialogWatch = Timer(timeInterval: 0.05, repeats: true) { _ in
                if app.modalWindow != nil { fputs("ACC-05: unexpected modal window\n", stderr); exit(1) }
            }
            RunLoop.main.add(dialogWatch, forMode: .common)
            let target = MenuApplication(bundleID: receiverID, name: "QA Receiver", isEnabled: true)
            var completions = 0
            openFolder(["open-first", "open-code"].contains(mode) ? first : second, with: target) {
                guard receiverID == id + ".receiver" else { exit(0) }
                completions += 1
                guard completions == 1 else {
                    fputs("ACC-05: duplicate completion for \(mode)\n", stderr)
                    exit(1)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    print("ACC-05 \(mode): completions=\(completions) within 1s after the first callback")
                    exit(0)
                }
            }
            app.run()
        case "forget":
            forgetFolderAccess()
            try check(defaults.synchronize(), "ACC-04: could not persist the cleared grant")
        case "forgotten":
            try check(defaults.object(forKey: key) == nil && defaults.bool(forKey: unrelated),
                      "ACC-04: forgotten grants persisted or another preference was removed")
            print("PASS ACC-04 another process observes cleared grants and the unrelated preference")
        case "cleanup", "preserve-open-folders":
            defaults.removePersistentDomain(forName: id)
            defaults.synchronize()
            if mode == "preserve-open-folders" {
                for item in [link, file, outside] where files.fileExists(atPath: item.path) { try files.removeItem(at: item) }
            } else if files.fileExists(atPath: scratch.path) {
                try files.removeItem(at: scratch)
            }
        default:
            throw Failure("Unknown test command")
        }
    }
}
