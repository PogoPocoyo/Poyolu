import Foundation
import MozillaAppServices
import PoyoluSync

/// Mozilla's logins component (the same one Firefox for iOS uses): an
/// encrypted local logins database plus its Sync engine. Calls into it block,
/// so they run one at a time on a private queue.
///
/// This is the only file that imports MozillaAppServices, because a few of
/// its type names (FxAConfig, SyncStatus) clash with Poyolu's.
final class LoginsEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.poyolu.logins")
    private let storage: LoginsStorage
    private let syncStateURL: URL

    private static let setUp: Void = {
        MozillaAppServices.initialize()
        Viaduct.shared.initialize(userAgent: "Poyolu/1.0 (iOS)")
    }()

    /// - Parameters:
    ///   - folder: where the database lives (excluded from device backups).
    ///   - key: the database encryption key, kept in the Keychain.
    init(folder: URL, key: String) throws {
        _ = Self.setUp
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folderURL = folder
        try? folderURL.setResourceValues(values)
        storage = try LoginsStorage(databasePath: folder.appendingPathComponent("logins.db").path,
                                    keyManager: createStaticKeyManager(key: key))
        syncStateURL = folder.appendingPathComponent("sync-state")
    }

    static func makeKey() throws -> String {
        _ = setUp
        return try createKey()
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    // MARK: Logins

    func list() async throws -> [SavedLogin] {
        try await run { try self.storage.list().map(Self.savedLogin) }
    }

    func add(_ fields: LoginFields) async throws -> SavedLogin {
        try await run { Self.savedLogin(try self.storage.add(login: Self.entry(fields, keeping: nil))) }
    }

    func update(id: String, to fields: LoginFields) async throws {
        try await run { () throws -> Void in
            let existing = try self.storage.get(id: id)
            _ = try self.storage.update(id: id, login: Self.entry(fields, keeping: existing))
        }
    }

    func delete(id: String) async throws {
        try await run { try self.storage.delete(id: id) }
    }

    func wipe() async throws {
        try await run { try self.storage.wipeLocal() }
    }

    // MARK: Sync

    struct Authorization: Sendable {
        var accessToken: String
        var syncKeyID: String
        var syncKey: String
        var tokenServerURL: String
        var deviceID: String
        var deviceName: String
    }

    /// Syncs only the passwords engine. Throws with Mozilla's own failure reason.
    func sync(_ auth: Authorization) async throws {
        try await run { () throws -> Void in
            self.storage.registerWithSyncManager()
            let syncStateURL = self.syncStateURL
            let persisted = try? String(contentsOf: syncStateURL, encoding: .utf8)
            let params = SyncParams(
                reason: .user,
                engines: .some(engines: ["passwords"]),
                engineChoicesModel: .account(enabledChanges: [:]),
                localEncryptionKeys: [:],
                authInfo: SyncAuthInfo(kid: auth.syncKeyID, fxaAccessToken: auth.accessToken,
                                       syncKey: auth.syncKey, tokenserverUrl: auth.tokenServerURL),
                persistedState: persisted,
                deviceSettings: DeviceSettings(fxaDeviceId: auth.deviceID, name: auth.deviceName, kind: .mobile)
            )
            let result = try SyncManagerComponent().sync(params: params)
            try? result.persistedState.write(to: syncStateURL, atomically: true, encoding: .utf8)
            if let failure = result.failures["passwords"] {
                throw LoginsSyncError(message: failure)
            }
            switch result.status {
            case .ok: return
            case .authError: throw LoginsSyncError(message: "Mozilla didn't accept the sign-in. Try signing in again.")
            case .networkError: throw LoginsSyncError(message: "Couldn't reach Mozilla's servers.")
            case .backedOff: throw LoginsSyncError(message: "Mozilla's servers asked Poyolu to wait before syncing again.")
            case .serviceError, .otherError: throw LoginsSyncError(message: "Sync failed on Mozilla's servers.")
            }
        }
    }

    func forgetSyncState() {
        try? FileManager.default.removeItem(at: syncStateURL)
    }

    // MARK: Mapping

    private static func savedLogin(_ login: Login) -> SavedLogin {
        func date(_ ms: Int64) -> Date? { ms > 0 ? Date(timeIntervalSince1970: Double(ms) / 1000) : nil }
        return SavedLogin(id: login.id,
                          fields: LoginFields(origin: login.origin, username: login.username, password: login.password,
                                              httpRealm: login.httpRealm, formActionOrigin: login.formActionOrigin),
                          timePasswordChanged: date(login.timePasswordChanged),
                          timeLastUsed: date(login.timeLastUsed))
    }

    /// Keeps the existing form field names so Zen still fills the form.
    private static func entry(_ fields: LoginFields, keeping existing: Login?) -> LoginEntry {
        let formAction = fields.httpRealm == nil ? (fields.formActionOrigin ?? fields.origin) : nil
        return LoginEntry(origin: fields.origin, httpRealm: fields.httpRealm, formActionOrigin: formAction,
                          usernameField: existing?.usernameField ?? "", passwordField: existing?.passwordField ?? "",
                          password: fields.password, username: fields.username)
    }
}

struct LoginsSyncError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}
