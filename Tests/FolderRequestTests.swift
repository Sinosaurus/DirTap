import Foundation

@main
struct FolderRequestTests {
    // This host test executable has no App Group. A cached Finder action must still work.
    static func checkHostMenuWithoutSharedGroup() throws {
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        defer { defaults.setVolatileDomain(original, forName: domain) }

        let editor = MenuApplication(bundleID: "com.example.Editor", name: "Editor", isEnabled: true)
        for apps in [[editor], []] {
            var arguments = original
            arguments["finderMenuSnapshot.v1"] = [
                "menuApplications.v1": try JSONEncoder().encode(apps),
                "interfaceLanguage.v1": "en"
            ] as [String: Any]
            defaults.setVolatileDomain(arguments, forName: domain)
            let loaded = try MenuConfiguration.load()
            precondition(loaded == apps && L10n.language == .english)
        }
    }

    static func checkDirectoryAccess(in scratch: URL) throws {
        let files = FileManager.default
        let root = scratch.appendingPathComponent("工作", isDirectory: true)
        let child = root.appendingPathComponent("项目", isDirectory: true)
        let nextProject = root.appendingPathComponent("另一个项目", isDirectory: true)
        let sibling = scratch.appendingPathComponent("工作备份", isDirectory: true)
        try files.createDirectory(at: child, withIntermediateDirectories: true)
        try files.createDirectory(at: nextProject, withIntermediateDirectories: false)
        try files.createDirectory(at: sibling, withIntermediateDirectories: false)
        for folder in [root, child, nextProject] {
            let resolved = try authorizedDirectory(folder, within: root)
            precondition(resolved.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().path)
        }

        let file = root.appendingPathComponent("笔记.txt")
        let link = root.appendingPathComponent("链接", isDirectory: true)
        try Data().write(to: file)
        try files.createSymbolicLink(at: link, withDestinationURL: sibling)
        for outside in [sibling, file, link] {
            precondition((try? authorizedDirectory(outside, within: root)) == nil,
                         "Out-of-scope target accepted: \(outside.path)")
        }
    }

    static func dictionary(at path: String) throws -> [String: Any] {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
    }

    static func main() throws {
        try checkHostMenuWithoutSharedGroup()
        let home = URL(fileURLWithPath: "/Users/fixture", isDirectory: true)
        let special = home.appendingPathComponent("中文 空格%#?&=+ 的目录", isDirectory: true)
        for folder in [home, special] {
            let request = FolderRequest.url(for: folder)!
            let wire = URLComponents(url: request, resolvingAgainstBaseURL: false)!
            precondition(wire.scheme == "local-mactools-terminalhere" && wire.host == "open")
            let item = wire.queryItems?.first
            precondition(wire.queryItems?.count == 1 && item?.name == "path" && item?.value == folder.path)
            precondition(FolderRequest.directory(from: request, home: home)?.path == folder.path)
        }
        precondition(FolderRequest.url(for: URL(string: "https://example.com/")!) == nil)
        let localFile = URL(string: "file://localhost/Users/fixture")!
        let localRequest = FolderRequest.url(for: localFile)!
        precondition(FolderRequest.directory(from: localRequest, home: home)?.path == home.path)
        let remoteFile = URL(string: "file://files.example.com/Users/fixture")!
        precondition(FolderRequest.url(for: remoteFile) == nil)

        func reject(_ string: String) {
            let request = URL(string: string)!
            precondition(FolderRequest.directory(from: request, home: home) == nil, "Unexpected accepted request: \(string)")
        }
        let route = "local-mactools-terminalhere://open"
        let code = "com.microsoft.VSCode"
        let codeRequest = FolderRequest.url(for: special, bundleID: code)!
        precondition(FolderRequest.parse(codeRequest, home: home)?.bundleID == code)
        precondition(FolderRequest.parse(codeRequest, home: home)?.directory.path == special.path)
        precondition(FolderRequest.parse(FolderRequest.url(for: home)!, home: home)?.bundleID == "com.apple.Terminal")
        precondition(MenuConfiguration.presets.filter(\.isEnabled).map(\.bundleID) == ["com.apple.Terminal"])
        for query in ["app=", "app=a/b", "app=com.apple.Terminal&app=other", "unknown=1"] {
            precondition(FolderRequest.parse(URL(string: "\(route)?path=/Users/fixture&\(query)")!, home: home) == nil)
        }
        reject("\(route)?path=/Users/fixture-other")
        reject("\(route)?path=/Users/fixture/%2E%2E/outside")
        reject("\(route)?path=relative")
        reject("\(route)?path=")
        reject("https://open?path=/Users/fixture")
        reject("local-mactools-terminalhere://wrong?path=/Users/fixture")
        reject("\(route)/other?path=/Users/fixture")
        reject("\(route)?path=/Users/fixture&path=/Users/fixture")

        let info = try dictionary(at: CommandLine.arguments[1])
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        precondition(schemes.contains("local-mactools-terminalhere"), "Payload app does not handle the request scheme")

        let sandbox = "com.apple.security.app-sandbox"
        let readOnly = "com.apple.security.files.user-selected.read-only"
        let bookmark = "com.apple.security.files.bookmarks.app-scope"
        let host = try dictionary(at: CommandLine.arguments[2])
        let ext = try dictionary(at: CommandLine.arguments[3])
        let shared = "com.apple.security.application-groups"
        for (rights, required) in [(host, Set([sandbox, readOnly, bookmark])), (ext, Set([sandbox]))] {
            let sandboxPermissions = Set(rights.keys.filter { $0.hasPrefix("com.apple.security.") })
            precondition(sandboxPermissions == required.union([shared]), "Unexpected signed permissions: \(sandboxPermissions)")
            precondition(rights[shared] as? [String] == ["group.local.mactools.TerminalHere"])
            for key in required {
                precondition(rights[key] as? Bool == true, "Missing signed entitlement: \(key)")
            }
        }
        try checkDirectoryAccess(in: URL(fileURLWithPath: CommandLine.arguments[4], isDirectory: true))
        print("通过：目录请求往返、路径与路由边界、目录授权范围、安装包内的 URL 注册和签名权限。")
    }
}
