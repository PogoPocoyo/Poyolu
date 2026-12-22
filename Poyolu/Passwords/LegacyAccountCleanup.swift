import Foundation
import PoyoluCore
import Security

/// One-way local upgrade. No legacy data is read, and no request is sent.
/// Keep the app's legacy Keychain group entitlement so installed copies can
/// remove old items. The share extension no longer needs the group.
enum LegacyAccountCleanup {
    nonisolated static func run() async {
        await Task.detached(priority: .utility) { removeLocalData() }.value
    }

    private nonisolated static func removeLocalData() {
        let defaults = UserDefaults.standard
        let completed = "poyolu.legacyAccountCleanup.v1"
        guard !defaults.bool(forKey: completed) else { return }

        for key in LegacyAccountData.preferenceKeys { defaults.removeObject(forKey: key) }
        UserDefaults(suiteName: "group.com.pogopocoyo.Poyolu")?.removeObject(forKey: LegacyAccountData.shareTargetKey)

        // Without an explicit access group, Security searches both of the app's
        // accessible groups. Match only the four retired item names.
        var success = true
        for account in LegacyAccountData.keychainAccounts {
            if !removeKeychainItem(account, service: "com.pogopocoyo.Poyolu") { success = false }
        }
        if !removeKeychainItem("probe", service: "com.pogopocoyo.Poyolu.team-probe") { success = false }
        if let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            do { try LegacyAccountData.removeFiles(in: folder) }
            catch { success = false }
        } else { success = false }

        // Retry on next launch if protected data was unavailable.
        if success { defaults.set(true, forKey: completed) }
    }

    private nonisolated static func removeKeychainItem(_ account: String, service: String) -> Bool {
        let query = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ] as [String: Any]
        let result = SecItemDelete(query as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}
