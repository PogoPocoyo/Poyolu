import Foundation
import LocalAuthentication
import Observation
import PoyoluSync
import UIKit
import UniformTypeIdentifiers

/// Zen Passwords: the logins Zen syncs to the Mozilla account, read and
/// (after the two-way check) edited through Mozilla's logins component.
///
/// Opt-in. Passwords are shown only after Face ID or the passcode, never
/// logged or put in backups, and copied only when the person taps Copy (and
/// then only to this device's clipboard, for one minute).
@MainActor
@Observable
final class ZenPasswordsModel {
    enum Phase: Equatable {
        case off
        case ready
        case syncing
    }

    private(set) var isEnabled: Bool
    private(set) var phase: Phase = .off
    /// Real logins (the check's dummy login is hidden).
    private(set) var logins: [SavedLogin] = []
    private(set) var pending: [PendingLoginEdit] = []
    private(set) var conflicts: [LoginConflict] = []
    private(set) var check: PasswordSyncCheck
    private(set) var lastSynced: Date?
    private(set) var lastError: String?
    /// Passwords can be seen and edited only while unlocked.
    private(set) var isUnlocked = false

    @ObservationIgnored private let sync: SyncModel
    @ObservationIgnored private let keychain = Keychain()
    @ObservationIgnored private var engine: LoginsEngine?
    @ObservationIgnored private var allLogins: [SavedLogin] = []

    private static let enabledKey = "zenPasswords.enabled"
    private static let checkKey = "zenPasswords.check"
    private static let lastSyncedKey = "zenPasswords.lastSynced"
    private static let databaseKeyItem = "zenPasswords.databaseKey"
    private static let pendingItem = "zenPasswords.pending"

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ZenPasswords", isDirectory: true)
    }

    init(sync: SyncModel) {
        self.sync = sync
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        check = defaults.data(forKey: Self.checkKey).flatMap { try? JSONDecoder().decode(PasswordSyncCheck.self, from: $0) }
            ?? PasswordSyncCheck()
        lastSynced = defaults.object(forKey: Self.lastSyncedKey) as? Date
        pending = keychain.value([PendingLoginEdit].self, for: Self.pendingItem) ?? []
        if isEnabled { phase = .ready }
    }

    var writesAllowed: Bool { check.writesAllowed }

    // MARK: Turning it on and off

    func enable() async {
        guard sync.isSignedIn else { return }
        isEnabled = true
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        phase = .ready
        await syncNow()
    }

    /// Removes the local copy of Zen Passwords. Nothing changes in Zen.
    func disable() async {
        if let engine = try? openEngine() {
            try? await engine.wipe()
            engine.forgetSyncState()
        }
        engine = nil
        try? FileManager.default.removeItem(at: Self.folder)
        keychain.remove(Self.databaseKeyItem)
        keychain.remove(Self.pendingItem)
        UserDefaults.standard.removeObject(forKey: Self.enabledKey)
        UserDefaults.standard.removeObject(forKey: Self.checkKey)
        UserDefaults.standard.removeObject(forKey: Self.lastSyncedKey)
        isEnabled = false
        phase = .off
        logins = []
        allLogins = []
        pending = []
        conflicts = []
        check = PasswordSyncCheck()
        lastSynced = nil
        lastError = nil
        isUnlocked = false
    }

    func signedOut() {
        Task { await disable() }
    }

    private func openEngine() throws -> LoginsEngine {
        if let engine { return engine }
        let key: String
        if let saved = keychain.data(for: Self.databaseKeyItem).flatMap({ String(data: $0, encoding: .utf8) }) {
            key = saved
        } else {
            key = try LoginsEngine.makeKey()
            try keychain.set(Data(key.utf8), for: Self.databaseKeyItem)
        }
        let opened = try LoginsEngine(folder: Self.folder, key: key)
        engine = opened
        return opened
    }

    // MARK: Lock

    func unlock() async -> Bool {
        if isUnlocked { return true }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            lastError = "Set a passcode on this device to see saved passwords."
            return false
        }
        isUnlocked = (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                        localizedReason: "Show and edit your Zen passwords")) == true
        return isUnlocked
    }

    func lock() {
        isUnlocked = false
    }

    // MARK: Sync

    /// Pulls the latest logins, applies pending edits that don't conflict,
    /// and pushes them. Edits that conflict wait for the person to choose.
    func syncNow() async {
        guard isEnabled, phase != .syncing else { return }
        phase = .syncing
        defer { phase = .ready }
        do {
            let engine = try openEngine()
            try await engine.sync(authorization())
            var current = try await engine.list()

            var applied = false
            var remaining: [PendingLoginEdit] = []
            var newConflicts: [LoginConflict] = []
            for action in LoginEditReconciler.plan(pending, current: current) {
                switch action {
                case .apply(let edit):
                    do {
                        try await apply(edit, with: engine)
                        applied = true
                    } catch {
                        remaining.append(edit)
                        lastError = "An edit couldn't be saved: \(error.localizedDescription)"
                    }
                case .conflict(let conflict):
                    remaining.append(conflict.edit)
                    newConflicts.append(conflict)
                case .drop:
                    break
                }
            }
            if applied {
                try await engine.sync(authorization())
                current = try await engine.list()
            }
            setPending(remaining)
            conflicts = newConflicts
            setLogins(current)
            if check.observe(current) {
                try await advanceCheck(with: engine)
            }
            saveCheck()
            lastSynced = Date()
            UserDefaults.standard.set(lastSynced, forKey: Self.lastSyncedKey)
            if newConflicts.isEmpty { lastError = nil }
        } catch {
            lastError = (error as? LoginsSyncError)?.message ?? sync.describe(error)
        }
    }

    private func authorization() async throws -> LoginsEngine.Authorization {
        let (token, account) = try await sync.syncAuthorization()
        return LoginsEngine.Authorization(accessToken: token, syncKeyID: account.syncKeyID, syncKey: account.syncKey,
                                          tokenServerURL: sync.client.config.tokenServerURL.absoluteString,
                                          deviceID: account.deviceID ?? "", deviceName: SyncModel.deviceName)
    }

    private func apply(_ edit: PendingLoginEdit, with engine: LoginsEngine) async throws {
        switch edit.kind {
        case .add:
            if let fields = edit.edited { _ = try await engine.add(fields) }
        case .update:
            if let id = edit.loginID, let fields = edit.edited { try await engine.update(id: id, to: fields) }
        case .delete:
            if let id = edit.loginID { try await engine.delete(id: id) }
        }
    }

    private func setLogins(_ all: [SavedLogin]) {
        allLogins = all
        logins = all.filter { !PasswordSyncCheck.isDummy($0) }
            .sorted { $0.displayHost.localizedStandardCompare($1.displayHost) == .orderedAscending }
    }

    private func setPending(_ edits: [PendingLoginEdit]) {
        pending = edits
        if edits.isEmpty {
            keychain.remove(Self.pendingItem)
        } else {
            try? keychain.setValue(edits, for: Self.pendingItem)
        }
    }

    func pendingEdit(for loginID: String) -> PendingLoginEdit? {
        pending.last { $0.loginID == loginID }
    }

    // MARK: Editing (only after the two-way check)

    func save(_ edit: PendingLoginEdit) async {
        guard writesAllowed, isUnlocked else { return }
        setPending(pending + [edit])
        await syncNow()
    }

    func resolve(_ conflict: LoginConflict, _ resolution: LoginConflict.Resolution) async {
        var edits = pending.filter { $0.id != conflict.id }
        if case .apply(let edit) = LoginEditReconciler.resolve(conflict, resolution) {
            edits.append(edit)
        }
        setPending(edits)
        conflicts.removeAll { $0.id == conflict.id }
        await syncNow()
    }

    func copyPassword(_ login: SavedLogin) {
        guard isUnlocked else { return }
        UIPasteboard.general.setItems([[UTType.plainText.identifier: login.fields.password]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
    }

    // MARK: The two-way check

    /// Step 1: add the dummy login and sync it to Zen.
    func startCheck() async {
        guard isEnabled else { return }
        check = PasswordSyncCheck()
        do {
            let engine = try openEngine()
            let dummy = try await engine.add(check.dummyFields)
            check.didAddDummy(id: dummy.id)
            saveCheck()
            await syncNow()
        } catch {
            lastError = "Couldn't start the check: \(error.localizedDescription)"
        }
    }

    /// Step 2 happens in Zen; once its edit arrives, Poyolu makes its own edit.
    private func advanceCheck(with engine: LoginsEngine) async throws {
        guard check.step == .waitingForZenToShowPoyoluEdit, let id = check.loginID else { return }
        try await engine.update(id: id, to: check.poyoluEditFields)
        try await engine.sync(authorization())
        setLogins(try await engine.list())
    }

    /// Step 3: the person saw Poyolu's edit in Zen. Writes are now allowed and
    /// the dummy login is deleted.
    func confirmZenShowsPoyoluEdit() async {
        check.personConfirmedZenShowsPoyoluEdit()
        saveCheck()
        guard check.writesAllowed, let id = check.loginID, let engine = try? openEngine() else { return }
        try? await engine.delete(id: id)
        await syncNow()
    }

    func restartCheck() async {
        if let id = check.loginID, let engine = try? openEngine() {
            try? await engine.delete(id: id)
        }
        check = PasswordSyncCheck()
        saveCheck()
        await syncNow()
    }

    private func saveCheck() {
        UserDefaults.standard.set(try? JSONEncoder().encode(check), forKey: Self.checkKey)
    }
}
