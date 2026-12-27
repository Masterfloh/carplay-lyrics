import Foundation

/// Which App Groups and Keychain groups may work after a sideloading tool re-signed and possibly renamed them.
/// These are only candidates: the app then writes and reads a probe in each and uses what really works.
public enum SharingCandidates {
    /// The provisioning profile is a signed container around a property list.
    public static func entitlements(inProfile data: Data) -> [String: Any] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let finish = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<finish.upperBound), options: [], format: nil) as? [String: Any]
        else { return [:] }
        return plist["Entitlements"] as? [String: Any] ?? [:]
    }
    /// App and widget must pick the same group, so the order never depends on where a name was found.
    public static func appGroups(info: [String: Any], entitlements: [String: Any]) -> [String] {
        var groups = info["ALTAppGroups"] as? [String] ?? []
        if let configured = info["LyricsAppGroup"] as? String { groups.append(configured) }
        groups += entitlements["com.apple.security.application-groups"] as? [String] ?? []
        return Array(Set(groups)).sorted()
    }
    public static func keychainGroups(teamPrefix: String?, info: [String: Any], entitlements: [String: Any]) -> [String] {
        let suffix = info["LyricsKeychainSuffix"] as? String
        // Simulator builds are signed without a team, so the group has no prefix there.
        var groups = [suffix].compactMap { $0 }
        if let teamPrefix, let suffix { groups.append(teamPrefix + "." + suffix) }
        // Free profiles allow "TEAMID.*". A wildcard is a permission, not a usable name.
        groups += (entitlements["keychain-access-groups"] as? [String] ?? []).filter { !$0.contains("*") && $0.contains("shared") }
        return Array(Set(groups)).sorted()
    }
}
