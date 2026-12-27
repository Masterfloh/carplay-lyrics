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
        "App Group: \(groupID ?? "unavailable"); shared Keychain: \(keychainGroup == nil ? "unavailable" : "candidate accessible"). Cross-process proof requires widget acknowledgement."
    }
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
            if let suffix = info["LyricsKeychainSuffix"] as? String { candidates.append(prefix + "." + suffix) }
        }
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

actor SharedStorage: DataStore {
    static let shared = SharedStorage()
    let resolution = SharingResolution.resolve()
    private var fallback: KeychainStore { KeychainStore(group: resolution.keychainGroup) }
    func read(_ key: String) throws -> Data? {
        if key == "tokens" { return try fallback.read(key) }
        if let container = resolution.container {
            let url = container.appendingPathComponent(key + ".json")
            if FileManager.default.fileExists(atPath: url.path) { return try Data(contentsOf: url) }
        }
        return try fallback.read(key)
    }
    func write(_ data: Data?, for key: String) throws {
        guard (data?.count ?? 0) <= 524_288 else { throw StorageFailure.tooLarge }
        if key == "tokens" { try fallback.write(data, key: key); return }
        if let container = resolution.container {
            let url = container.appendingPathComponent(key + ".json")
            if let data { try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
            else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        // Also seed the fallback, so stripping App Groups during a later re-sign remains visible/recoverable.
        try fallback.write(data, key: key)
    }
    func loadSnapshot() -> SongSnapshot? {
        guard let data = try? read("snapshot") else { return nil }
        return try? JSONDecoder().decode(SongSnapshot.self, from: data)
    }
    func saveSnapshot(_ snapshot: SongSnapshot) throws { try write(JSONEncoder().encode(snapshot), for: "snapshot") }
    func loadSettings() -> Settings {
        guard let data = try? read("settings"), let result = try? JSONDecoder().decode(Settings.self, from: data) else { return Settings() }
        return result.validated()
    }
}
