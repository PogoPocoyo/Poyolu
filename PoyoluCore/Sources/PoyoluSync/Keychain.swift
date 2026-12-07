#if canImport(Security)
import Foundation
import Security

/// Small Keychain wrapper for Poyolu's secrets (the Mozilla account, Zen
/// Passwords' database key and pending edits). Items are this-device-only
/// and are never part of Poyolu's JSON backups.
public struct Keychain: Sendable {
    public let service: String
    public let accessGroup: String?

    public init(service: String = "com.pogopocoyo.Poyolu", accessGroup: String? = nil) {
        self.service = service
        self.accessGroup = accessGroup
    }

    /// The Keychain shared between the app and its Share extension, if the
    /// signed build has the keychain-access-groups entitlement. Otherwise
    /// the app's own Keychain.
    public static func shared() -> Keychain {
        if let prefix = teamPrefix() {
            let group = "\(prefix).com.pogopocoyo.Poyolu.shared"
            let candidate = Keychain(accessGroup: group)
            if candidate.isUsable { return candidate }
        }
        return Keychain()
    }

    private var isUsable: Bool {
        let probe = "poyolu.probe"
        guard (try? set(Data([1]), for: probe)) != nil else { return false }
        remove(probe)
        return true
    }

    /// The team ID prefix the app was signed with, read from a probe item.
    static func teamPrefix() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.pogopocoyo.Poyolu.team-probe",
            kSecAttrAccount as String: "probe",
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            var add = query
            add.removeValue(forKey: kSecReturnAttributes as String)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
            status = SecItemCopyMatching(query as CFDictionary, &result)
        }
        guard status == errSecSuccess, let attributes = result as? [String: Any],
              let group = attributes[kSecAttrAccessGroup as String] as? String else { return nil }
        return group.split(separator: ".").first.map(String.init)
    }

    private func base(_ key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    public func data(for key: String) -> Data? {
        var query = base(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    public struct Failure: Error { public let status: OSStatus }

    public func set(_ data: Data, for key: String) throws {
        let query = base(key)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func remove(_ key: String) {
        SecItemDelete(base(key) as CFDictionary)
    }

    public func value<T: Decodable>(_ type: T.Type, for key: String) -> T? {
        data(for: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    public func setValue<T: Encodable>(_ value: T, for key: String) throws {
        try set(JSONEncoder().encode(value), for: key)
    }
}
#endif
