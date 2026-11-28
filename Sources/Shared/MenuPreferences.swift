import Foundation
import Security

enum MenuPreferences {
    enum Key: String, CaseIterable {
        case applications = "menuApplications.v1"
        case language = "interfaceLanguage.v1"
    }

    private struct Unavailable: LocalizedError {
        var errorDescription: String? { L10n.shared("configuration.groupUnavailable") }
    }

    private static let snapshotKey = "finderMenuSnapshot.v1"
    private static let isFinderExtension = Bundle.main.object(forInfoDictionaryKey: "NSExtension") != nil
    private static let groupID: String? = {
        guard let task = SecTaskCreateFromSelf(nil),
              let groups = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) as? [String] else { return nil }
        return groups.first
    }()
    static let shared = groupID.flatMap { UserDefaults(suiteName: $0) }

    static func value(for key: Key) throws -> Any? {
        if isFinderExtension {
            guard let shared else { throw Unavailable() }
            return shared.object(forKey: key.rawValue)
        }
        if let snapshot = UserDefaults.standard.dictionary(forKey: snapshotKey) {
            return snapshot[key.rawValue]
        }
        // Import settings from earlier builds once, including an intentionally empty app list.
        let snapshot = storeHostSnapshot(from: try accessibleGroup())
        return snapshot[key.rawValue]
    }

    static func set(_ value: Any, for key: Key) throws {
        let group = try accessibleGroup()
        // If publishing is interrupted, the next host will import the committed settings.
        let host = UserDefaults.standard
        host.removeObject(forKey: snapshotKey)
        host.synchronize()
        group.set(value, forKey: key.rawValue)
        group.synchronize()
        _ = storeHostSnapshot(from: group)
    }

    private static func accessibleGroup() throws -> UserDefaults {
        guard let groupID, let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else {
            throw Unavailable()
        }
        // A denied preferences lookup can look like a fresh installation. Verify read access
        // before recording an empty snapshot or publishing an edit to the extension.
        guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil else { throw Unavailable() }
        guard let shared else { throw Unavailable() }
        return shared
    }

    private static func storeHostSnapshot(from group: UserDefaults) -> [String: Any] {
        var values: [String: Any] = [:]
        for key in Key.allCases {
            values[key.rawValue] = group.object(forKey: key.rawValue)
        }
        UserDefaults.standard.set(values, forKey: snapshotKey)
        UserDefaults.standard.synchronize()
        return values
    }
}
