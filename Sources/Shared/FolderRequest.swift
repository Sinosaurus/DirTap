import Darwin
import Foundation

enum FolderRequest {
    static let scheme = "local-mactools-terminalhere"
    private static let terminal = "com.apple.Terminal"

    // The sandbox's home directory points to the app container.
    static var userHome: URL? {
        guard let path = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    static func validBundleID(_ id: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        return !id.isEmpty && id.rangeOfCharacter(from: allowed.inverted) == nil
    }

    static func url(for directory: URL, bundleID: String = "com.apple.Terminal") -> URL? {
        guard validBundleID(bundleID), directory.isFileURL,
              directory.host == nil || directory.host == "" || directory.host == "localhost" else {
            return nil
        }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "open"
        parts.queryItems = [URLQueryItem(name: "path", value: directory.path)]
        if bundleID != terminal {
            parts.queryItems?.append(URLQueryItem(name: "app", value: bundleID))
        }
        return parts.url
    }

    static func parse(_ request: URL, home: URL) -> (directory: URL, bundleID: String)? {
        guard let parts = URLComponents(url: request, resolvingAgainstBaseURL: false),
              parts.scheme == scheme, parts.host == "open", parts.path.isEmpty,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let items = parts.queryItems, let path = items.first(where: { $0.name == "path" })?.value,
              path.hasPrefix("/"), !path.utf8.contains(0) else {
            return nil
        }
        let app = items.first(where: { $0.name == "app" })?.value
        guard items.count == 1 || (items.count == 2 && app != nil),
              validBundleID(app ?? terminal) else { return nil }
        let components = (path as NSString).pathComponents
        guard !components.contains(".."), !components.contains("."),
              components.starts(with: home.standardizedFileURL.pathComponents) else { return nil }
        return (URL(fileURLWithPath: path, isDirectory: true), app ?? terminal)
    }

    static func directory(from request: URL, home: URL) -> URL? {
        guard let parsed = parse(request, home: home), parsed.bundleID == terminal else { return nil }
        return parsed.directory
    }
}
