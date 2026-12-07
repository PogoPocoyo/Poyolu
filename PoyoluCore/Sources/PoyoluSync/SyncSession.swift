import Foundation

/// Everything Poyolu shows from Sync, fetched in one pass. Read-only: Poyolu
/// never writes to the tabs, clients or spaces collections, so desktop tabs
/// are never closed, moved or overwritten.
public struct SyncSnapshot: Equatable, Sendable {
    public var devices: [SyncedDevice]
    public var spaces: ZenSpacesSnapshot
    /// True when the account has no Zen spaces records (Spaces sync off, or not Zen).
    public var hasSpaces: Bool { !spaces.isEmpty }
    public var fetchedAt: Date

    public init(devices: [SyncedDevice], spaces: ZenSpacesSnapshot, fetchedAt: Date) {
        self.devices = devices
        self.spaces = spaces
        self.fetchedAt = fetchedAt
    }

    public func groups(for device: SyncedDevice) -> DeviceTabGroups {
        DeviceTabGroups.group(device, spaces: spaces)
    }
}

/// Holds short-lived tokens for one signed-in account and talks to storage.
public actor SyncSession {
    public let client: FxAClient
    public private(set) var account: FxAAccountState
    private var access: FxAClient.AccessToken?
    private var token: SyncToken?
    private var keys: CollectionKeys?

    public init(client: FxAClient, account: FxAAccountState) {
        self.client = client
        self.account = account
    }

    public func update(account: FxAAccountState) {
        self.account = account
    }

    /// A storage client with fresh credentials.
    public func storage(now: Date = Date()) async throws -> SyncStorageClient {
        if let token, token.expiresAt > now {
            return SyncStorageClient(token: token, transport: client.transport)
        }
        if access == nil || access!.expiresAt <= now {
            access = try await client.accessToken(for: account)
        }
        let fresh = try await client.syncToken(accessToken: access!.token, account: account, now: now)
        token = fresh
        return SyncStorageClient(token: fresh, transport: client.transport)
    }

    public func collectionKeys() async throws -> CollectionKeys {
        if let keys { return keys }
        let fetched = try await storage().collectionKeys(account: account.syncKeyBundle())
        keys = fetched
        return fetched
    }

    /// Fetches devices, their open tabs and Zen spaces.
    public func fetchSnapshot(now: Date = Date()) async throws -> SyncSnapshot {
        let storage = try await storage(now: now)
        let keys = try await collectionKeys()
        let clients = decryptRecords(try await storage.fetchCollection("clients"), keys: keys.keys(for: "clients")).map(\.object)
        let tabs = decryptRecords(try await storage.fetchCollection("tabs"), keys: keys.keys(for: "tabs"))
        let spaceRecords = decryptRecords(try await storage.fetchCollection("spaces"), keys: keys.keys(for: "spaces")).map(\.object)
        return SyncSnapshot(devices: RemoteTabsParser.devices(clients: clients, tabs: tabs),
                            spaces: ZenSpacesSnapshot.parse(spaceRecords), fetchedAt: now)
    }

    /// Forget cached tokens (after a 401, or on sign-out).
    public func reset() {
        access = nil
        token = nil
        keys = nil
    }
}
