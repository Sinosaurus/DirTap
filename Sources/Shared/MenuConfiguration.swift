import Foundation

struct MenuApplication: Codable, Equatable, Identifiable {
    let bundleID: String
    var name: String
    var isEnabled: Bool
    var id: String { bundleID }
    var displayName: String { bundleID == "com.apple.Terminal" ? L10n.shared("app.terminal") : name }
}

enum MenuConfiguration {
    static let presets = [
        MenuApplication(bundleID: "com.apple.Terminal", name: "Terminal", isEnabled: true),
        MenuApplication(bundleID: "com.microsoft.VSCode", name: "Visual Studio Code", isEnabled: false),
        MenuApplication(bundleID: "com.googlecode.iterm2", name: "iTerm2", isEnabled: false)
    ]

    private enum ConfigurationError: LocalizedError {
        case invalidApplications

        var errorDescription: String? {
            L10n.shared("configuration.invalidApplications")
        }
    }

    private static func validate(_ apps: [MenuApplication]) throws {
        var ids = Set<String>()
        for app in apps {
            guard !app.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !app.name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  FolderRequest.validBundleID(app.bundleID),
                  ids.insert(app.bundleID.lowercased()).inserted else {
                throw ConfigurationError.invalidApplications
            }
        }
    }

    static func load() throws -> [MenuApplication] {
        guard let stored = try MenuPreferences.value(for: .applications) else { return presets }
        guard let data = stored as? Data else { throw ConfigurationError.invalidApplications }
        let apps = try JSONDecoder().decode([MenuApplication].self, from: data)
        try validate(apps)
        return apps
    }

    static func save(_ apps: [MenuApplication]) throws {
        try validate(apps)
        let data = try JSONEncoder().encode(apps)
        try MenuPreferences.set(data, for: .applications)
    }
}
