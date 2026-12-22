import Foundation

/// Old account data only. Never sweep the app's state directory or its shared preferences.
public enum LegacyAccountData {
    public static let keychainAccounts = ["fxa.account", "zenPasswords.databaseKey", "zenPasswords.pending", "poyolu.probe"]
    public static let preferenceKeys = ["sync.status", "zenPasswords.enabled", "zenPasswords.check", "zenPasswords.lastSynced"]
    public static let shareTargetKey = "sendTabDevices"

    public static func removeFiles(in applicationSupport: URL) throws {
        let browser = applicationSupport.appendingPathComponent("Poyolu", isDirectory: true)
        let files = ["zen-sync.json", "zen-backup-bookmarks.json", "zen-backup-essentials.json"]
            .map { browser.appendingPathComponent($0) }
        for url in files + [applicationSupport.appendingPathComponent("ZenPasswords", isDirectory: true)] {
            do { try FileManager.default.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
        }
    }
}
