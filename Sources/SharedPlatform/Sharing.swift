import Foundation
import Security
import LyricsCore

enum StorageFailure: Error, LocalizedError {
    case keychain(OSStatus), tooLarge
    var errorDescription: String? {
        switch self {
        case .keychain(let status): "Keychain status \(status)"
        case .tooLarge: "Shared snapshot exceeds 512 KB"
        }
    }
}

struct KeychainStore: Sendable {
    let group: String?
    private let service = "org.carplaylyrics.storage.v1"
    func query(_ key: String) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                               kSecAttrService as String: service, kSecAttrAccount as String: key]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }
    func read(_ key: String) throws -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw StorageFailure.keychain(status) }
        return value as? Data
    }
    func write(_ data: Data?, key: String) throws {
        let q = query(key)
        guard let data else {
            let status = SecItemDelete(q as CFDictionary)
            guard [errSecSuccess, errSecItemNotFound].contains(status) else { throw StorageFailure.keychain(status) }
            return
        }
        let attributes: [String: Any] = [kSecValueData as String: data,
                                        kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(q.merging(attributes) { _, value in value } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw StorageFailure.keychain(status) }
    }
    static func teamPrefix() -> String? {
        let local = KeychainStore(group: nil)
        let key = "prefix-probe"
        try? local.write(Data([1]), key: key)
        var q = local.query(key)
        q[kSecReturnAttributes as String] = true
        var value: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess,
              let attributes = value as? [String: Any],
              let group = attributes[kSecAttrAccessGroup as String] as? String else { return nil }
        return group.split(separator: ".").first.map(String.init)
    }
}

struct SharingResolution: Sendable {
    var container: URL?
    var groupID: String?
    var keychainGroup: String?
    var description: String {
        "App Group: \(groupID == nil ? "unavailable" : "works"). Shared Keychain: \(keychainGroup == nil ? "unavailable" : "works")."
    }
    var available: Bool { container != nil || keychainGroup != nil }
    static func resolve() -> SharingResolution {
        let info = Bundle.main.infoDictionary ?? [:]
        var groups = info["ALTAppGroups"] as? [String] ?? []
        if let configured = info["LyricsAppGroup"] as? String { groups.append(configured) }
        // The profile is metadata only; access probes, not its claims, decide usability.
        var profileEntitlements: [String: Any] = [:]
        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: url),
           let start = data.range(of: Data("<?xml".utf8)),
           let finish = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
           let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<finish.upperBound], format: nil) as? [String: Any] {
            profileEntitlements = plist["Entitlements"] as? [String: Any] ?? [:]
            groups += profileEntitlements["com.apple.security.application-groups"] as? [String] ?? []
        }
        var result = SharingResolution()
        for id in Array(Set(groups)).sorted() {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) {
                let probe = url.appendingPathComponent("probe-\(UUID().uuidString)")
                do {
                    try Data([42]).write(to: probe, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    defer { try? FileManager.default.removeItem(at: probe) }
                    guard try Data(contentsOf: probe) == Data([42]) else { continue }
                    result.container = url; result.groupID = id; break
                } catch { continue }
            }
        }
        var candidates: [String] = []
        if let prefix = KeychainStore.teamPrefix() {
            candidates.append(prefix + ".org.carplaylyrics.shared")
        }
        // Simulator builds are signed without a team, so the group has no prefix there.
        if let suffix = info["LyricsKeychainSuffix"] as? String { candidates.append(suffix) }
        candidates += (profileEntitlements["keychain-access-groups"] as? [String] ?? []).filter {
            !$0.contains("*") && $0.contains("shared")
        }
        for candidate in Array(Set(candidates)).sorted() {
            let store = KeychainStore(group: candidate)
            let key = "sharing-probe-\(UUID().uuidString)"
            do {
                try store.write(Data([7]), key: key)
                defer { try? store.write(nil, key: key) }
                if try store.read(key) == Data([7]) { result.keychainGroup = candidate; break }
            } catch { continue }
        }
        return result
    }
}

/// Storage for the app and the widget. Uses whatever survived re-signing: App Group files, a shared Keychain group,
/// and as a last resort private storage, so that at least each process on its own keeps working.
actor SharedStorage: DataStore {
    static let shared = SharedStorage()
    nonisolated let resolution = SharingResolution.resolve()
    private static let secrets: Set<String> = ["tokens", "widget-tokens", "widget-origin"]
    private var keychain: KeychainStore { KeychainStore(group: resolution.keychainGroup) }
    private let privateFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Private")

    func read(_ key: String) throws -> Data? {
        if Self.secrets.contains(key) { return try keychain.read(key) }
        if let container = resolution.container, let data = try readFile(key, in: container) { return data }
        if let data = try? keychain.read(key) { return data }
        return try readFile(key, in: privateFolder)
    }
    func write(_ data: Data?, for key: String) throws { try write(data, for: key, mirror: false) }
    /// `mirror` also fills the slower Keychain copy, for the case that only one of the two processes got the App Group.
    func write(_ data: Data?, for key: String, mirror: Bool) throws {
        guard (data?.count ?? 0) <= 524_288 else { throw StorageFailure.tooLarge }
        if Self.secrets.contains(key) { try keychain.write(data, key: key); return }
        if let container = resolution.container {
            try writeFile(data, key, in: container)
            if mirror || data == nil { try? keychain.write(data, key: key) }
            return
        }
        do { try keychain.write(data, key: key) } catch { try writeFile(data, key, in: privateFolder) }
    }
    private func readFile(_ key: String, in folder: URL) throws -> Data? {
        let url = folder.appendingPathComponent(key + ".json")
        return FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
    }
    private func writeFile(_ data: Data?, _ key: String, in folder: URL) throws {
        let url = folder.appendingPathComponent(key + ".json")
        if let data {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The phone is locked while driving; stricter protection would make the files unreadable.
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
    func saveSnapshot(_ snapshot: SongSnapshot, mirror: Bool) throws { try write(JSONEncoder().encode(snapshot), for: "snapshot", mirror: mirror) }
    func loadSnapshot() -> SongSnapshot? {
        guard let data = try? read("snapshot") else { return nil }
        return try? JSONDecoder().decode(SongSnapshot.self, from: data)
    }
    func loadSettings() -> Settings {
        guard let data = try? read("settings"), let result = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return result.validated()
    }
    /// A tap on the widget's refresh button, consumed by the next timeline request.
    func requestRefresh() { try? write(JSONEncoder().encode(Date()), for: "refresh-request") }
    func takeRefreshRequest() -> Bool {
        guard let data = try? read("refresh-request"), let date = try? JSONDecoder().decode(Date.self, from: data) else { return false }
        try? write(nil, for: "refresh-request")
        return abs(date.timeIntervalSinceNow) < 30
    }
}
