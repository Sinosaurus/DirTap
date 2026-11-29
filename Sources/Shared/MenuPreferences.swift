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
        if let snapshot = UserDefaults.standard.dictionary(forKey: snapshotKey), !snapshot.isEmpty {
            return snapshot[key.rawValue]
        }
        // Import settings from earlier builds once, including an intentionally empty app list.
        let snapshot = storeHostSnapshot(from: try accessibleGroup().defaults)
        return snapshot[key.rawValue]
    }

    static func set(_ value: Any, for key: Key) throws {
        let (group, groupID) = try accessibleGroup()
        // If publishing is interrupted, the next host will import the committed settings.
        let host = UserDefaults.standard
        let previousSnapshot = host.dictionary(forKey: snapshotKey)
        let previousValue = group.object(forKey: key.rawValue)
        host.removeObject(forKey: snapshotKey)
        host.synchronize()
        guard publish(value, for: key, in: groupID) else {
            _ = publish(previousValue, for: key, in: groupID)
            host.set(previousSnapshot, forKey: snapshotKey)
            host.synchronize()
            throw Unavailable()
        }
        _ = storeHostSnapshot(from: group)
    }

    private static func accessibleGroup() throws -> (defaults: UserDefaults, id: String) {
        guard let groupID, let shared,
              CFPreferencesSynchronize(groupID as CFString, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw Unavailable()
        }
        return (shared, groupID)
    }

    private static func publish(_ value: Any?, for key: Key, in groupID: String) -> Bool {
        let domain = groupID as CFString
        CFPreferencesSetValue(key.rawValue as CFString, value as AnyObject?, domain,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private static func storeHostSnapshot(from group: UserDefaults) -> [String: Any] {
        var values: [String: Any] = [:]
        for key in Key.allCases {
            values[key.rawValue] = group.object(forKey: key.rawValue)
        }
        // A temporarily unreadable suite can look empty. Retry migration on the next
        // read. An explicitly saved empty application list still has a data value.
        if !values.isEmpty {
            UserDefaults.standard.set(values, forKey: snapshotKey)
            UserDefaults.standard.synchronize()
        }
        return values
    }
}
