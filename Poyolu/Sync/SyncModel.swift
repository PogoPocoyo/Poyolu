import Foundation
import Observation
import PoyoluSync
import UIKit

/// The Mozilla account, Sync (devices, their tabs, Zen spaces) and Send Tab.
/// Open tabs, devices and history are only read. Bookmarks and Zen's
/// Essentials sync both ways through `afterRefresh` (see ZenSyncStore).
@MainActor
@Observable
final class SyncModel {
    /// Account details safe to show. The secrets stay in `account`.
    private(set) var email: String?
    private(set) var displayName: String?
    private(set) var status: SyncStatus
    private(set) var snapshot: SyncSnapshot?
    /// Other devices on the account that can receive tabs.
    private(set) var sendTargets: [FxAClient.Device] = []
    /// Called with tabs another device sent to this one.
    @ObservationIgnored var onReceivedTabs: (@MainActor ([SendTab.Entry]) -> Void)?
    /// Called after signing out, so account-bound data (Zen Passwords) is removed.
    @ObservationIgnored var onSignOut: (@MainActor () -> Void)?
    /// Runs after each successful refresh with fresh tokens (two-way sync).
    @ObservationIgnored var afterRefresh: (@MainActor (SyncSession) async -> Void)?

    @ObservationIgnored private(set) var account: FxAAccountState?
    @ObservationIgnored let client: FxAClient
    @ObservationIgnored private let keychain: Keychain
    @ObservationIgnored private var session: SyncSession?
    @ObservationIgnored private var accountGeneration = UUID()
    @ObservationIgnored private var receivingFor: UUID?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    static let accountKey = "fxa.account"
    static let statusKey = "sync.status"
    nonisolated static let sendTargetsKey = "sendTabDevices"

    init(keychain: Keychain = .shared(), transport: HTTPTransport = URLSessionTransport()) {
        self.keychain = keychain
        client = FxAClient(config: .production, transport: transport)
        // The legacy flow impersonated Firefox's OAuth client. Do not restore
        // that session or attempt any automatic sign-in or sync.
        status = SyncStatus()
        SharedSendTargets.save([])
    }

    var isSignedIn: Bool { account != nil }

    static var deviceName: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "Poyolu on iPad" : "Poyolu on iPhone"
    }

    private func setAccount(_ account: FxAAccountState?, persist: Bool = true) {
        self.account = account
        email = account?.email
        displayName = account?.displayName
        if let account {
            if let session { Task { await session.update(account: account) } } else {
                session = SyncSession(client: client, account: account)
            }
            if persist { try? keychain.setValue(account, for: Self.accountKey) }
        } else {
            session = nil
            keychain.remove(Self.accountKey)
        }
    }

    private func setStatus(_ status: SyncStatus) {
        self.status = status
        UserDefaults.standard.set(try? JSONEncoder().encode(status), forKey: Self.statusKey)
    }

    func signOut() async {
        guard let account else { return }
        accountGeneration = UUID()
        receivingFor = nil
        refreshTask?.cancel()
        refreshTask = nil
        setAccount(nil)
        snapshot = nil
        sendTargets = []
        SharedSendTargets.save([])
        setStatus(SyncStatus())
        onSignOut?()
        await client.signOut(account)
    }

    // MARK: Sync

    /// Fetches devices, their tabs and Zen spaces. Safe to call often; a
    /// refresh already running is reused.
    func refresh() async {
        if let refreshTask { return await refreshTask.value }
        let generation = accountGeneration
        let task = Task { await performRefresh(generation: generation) }
        refreshTask = task
        await task.value
        if generation == accountGeneration { refreshTask = nil }
    }

    private func performRefresh(generation: UUID) async {
        guard isCurrent(generation), let session, account != nil else { return }
        var status = self.status
        status.state = .syncing
        setStatus(status)
        do {
            let snapshot = try await withAuthRetry(session, generation: generation) { try await session.fetchSnapshot() }
            guard isCurrent(generation) else { return }
            self.snapshot = snapshot
            await refreshSendTargets(generation: generation)
            guard isCurrent(generation) else { return }
            if let afterRefresh { await afterRefresh(session) }
            guard isCurrent(generation) else { return }
            setStatus(SyncStatus(state: .idle, lastSynced: snapshot.fetchedAt, lastError: nil))
        } catch {
            guard isCurrent(generation) else { return }
            setStatus(SyncStatus(state: .failed, lastSynced: status.lastSynced, lastError: describe(error)))
        }
    }

    /// Refreshes when the last sync is older than `interval` (app opened).
    func refreshIfStale(_ interval: TimeInterval = 120) async {
        guard isSignedIn else { return }
        if let last = status.lastSynced, Date().timeIntervalSince(last) < interval { return }
        await refresh()
    }

    private func isCurrent(_ generation: UUID) -> Bool {
        generation == accountGeneration && !Task.isCancelled
    }

    private func refreshSendTargets(generation: UUID) async {
        guard let account, let devices = try? await client.devices(account),
              isCurrent(generation) else { return }
        sendTargets = devices.filter { !$0.isCurrentDevice && $0.sendTabKeys != nil }
        SharedSendTargets.save(sendTargets.map { SharedSendTargets.Target(id: $0.id, name: $0.name, keys: $0.sendTabKeys ?? "") })
    }

    /// Retries once with fresh tokens if the server says they expired.
    private func withAuthRetry<T>(_ session: SyncSession, generation: UUID, _ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch let error as FxAError {
            guard case .http(401, _) = error, isCurrent(generation) else { throw error }
            await session.reset()
            guard isCurrent(generation) else { throw CancellationError() }
            return try await body()
        } catch SyncStorageError.server(status: 401) {
            guard isCurrent(generation) else { throw CancellationError() }
            await session.reset()
            guard isCurrent(generation) else { throw CancellationError() }
            return try await body()
        }
    }

    // MARK: Send Tab

    /// Sends a normal tab to another device. Private tabs are refused here
    /// as well as hidden in the UI.
    func send(url: URL, title: String, isPrivate: Bool, to device: FxAClient.Device) async -> String {
        guard !isPrivate else { return "Private tabs can't be sent." }
        guard let account else { return "Sign in to send tabs." }
        do {
            try await client.sendTab(title: title, url: url, to: device, account: account)
            return "Sent to \(device.name)"
        } catch {
            return "Couldn't send: \(describe(error))"
        }
    }

    /// Opens tabs that other devices sent here. Called when Poyolu becomes active.
    func receiveTabs() async {
        guard var account, receivingFor == nil else { return }
        let generation = accountGeneration
        receivingFor = generation
        defer { if receivingFor == generation { receivingFor = nil } }
        do {
            let result = try await client.receiveTabs(account)
            guard isCurrent(generation) else { return }
            guard result.nextIndex != account.commandIndex || !result.tabs.isEmpty else { return }
            account.commandIndex = result.nextIndex
            setAccount(account)
            if !result.tabs.isEmpty { onReceivedTabs?(result.tabs) }
        } catch {
            // Quietly try again next time; status shows Sync errors.
        }
    }

    /// An access token for the Sync scope, for Mozilla's logins component.
    func syncAuthorization() async throws -> (accessToken: String, account: FxAAccountState) {
        guard let account else { throw FxAError.notSignedIn }
        let generation = accountGeneration
        let token = try await client.accessToken(for: account)
        guard isCurrent(generation) else { throw FxAError.notSignedIn }
        return (token.token, account)
    }

    func describe(_ error: Error) -> String {
        if let error = error as? FxAError { return error.description }
        if let error = error as? SyncStorageError { return error.description }
        if let error = error as? SyncCryptoError { return error.description }
        return error.localizedDescription
    }
}

/// Devices the Share extension can send to. Device names and their (already
/// encrypted) Send Tab keys only; the account itself stays in the Keychain.
enum SharedSendTargets {
    struct Target: Codable {
        var id: String
        var name: String
        var keys: String
    }

    static func save(_ targets: [Target]) {
        UserDefaults(suiteName: SharedInbox.appGroup)?.set(try? JSONEncoder().encode(targets), forKey: SyncModel.sendTargetsKey)
    }
}
