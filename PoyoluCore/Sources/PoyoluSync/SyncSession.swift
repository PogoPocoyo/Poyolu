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

// MARK: - Two-way sync (bookmarks and Zen Essentials)

/// The server's bookmarks tree and the collection's time, for a merge.
public struct BookmarksFetch: Sendable {
    public var nodes: [String: BookmarkNode]
    public var modified: Double
}

/// Zen's Essentials, its layout record (JSON) and the collection's time.
public struct EssentialsFetch: Sendable {
    public var essentials: [ZenEssential]
    public var layout: String?
    public var modified: Double
}

extension SyncSession {
    /// Collection time first, then the records: if anything changes in
    /// between, the later write is refused (412) rather than overwriting it.
    private func fetchDecrypted(_ collection: String) async throws -> (objects: [[String: Any]], modified: Double) {
        let storage = try await storage()
        let keys = try await collectionKeys()
        let modified = try await storage.collectionTimestamps()[collection] ?? 0
        let objects = decryptRecords(try await storage.fetchCollection(collection), keys: keys.keys(for: collection)).map(\.object)
        return (objects, modified)
    }

    public func fetchBookmarks() async throws -> BookmarksFetch {
        let fetched = try await fetchDecrypted("bookmarks")
        return BookmarksFetch(nodes: BookmarkNode.parse(fetched.objects), modified: fetched.modified)
    }

    public func fetchEssentials() async throws -> EssentialsFetch {
        let fetched = try await fetchDecrypted("spaces")
        let parsed = ZenEssential.parse(fetched.objects)
        let layout = parsed.layout.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
            .map { String(decoding: $0, as: UTF8.self) }
        return EssentialsFetch(essentials: parsed.essentials, layout: layout, modified: fetched.modified)
    }

    /// Uploads a bookmarks merge. Returns the collection's new time.
    public func writeBookmarks(_ result: BookmarkMergeResult, since modified: Double) async throws -> Double {
        try await write("bookmarks", BookmarkNode.records(for: result), since: modified)
    }

    /// Uploads Essentials changes: tab records, tombstones and the layout.
    public func writeEssentials(_ result: EssentialsMergeResult, layout: String?, since modified: Double) async throws -> Double {
        guard !result.upload.isEmpty || !result.removeThere.isEmpty else { return modified }
        let current = layout.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
        var records = result.upload.map { $0.cleartext() }
        records += result.removeThere.map { ["id": $0, "deleted": true] }
        records.append(ZenEssential.layout(current, adding: result.upload.map(\.id), removing: Set(result.removeThere)))
        return try await write("spaces", records, since: modified)
    }

    /// Encrypts and posts records, at most 100 a request (the server's
    /// limit). Each request is refused if anything else wrote to the
    /// collection since, so a change made in Zen meanwhile is never lost;
    /// the time is chained from Poyolu's own previous request.
    private func write(_ collection: String, _ records: [[String: Any]], since modified: Double) async throws -> Double {
        guard !records.isEmpty else { return modified }
        let storage = try await storage()
        let keys = try await collectionKeys().keys(for: collection)
        var encrypted: [(id: String, payload: EncryptedPayload)] = []
        for record in records {
            guard let id = record["id"] as? String else { continue }
            let data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
            encrypted.append((id, try EncryptedPayload.encrypt(data, with: keys)))
        }
        var since = modified
        for start in stride(from: 0, to: encrypted.count, by: 100) {
            let chunk = Array(encrypted[start..<min(start + 100, encrypted.count)])
            since = max(since, try await storage.postRecords(collection, chunk, ifUnmodifiedSince: since > 0 ? since : nil))
        }
        return since
    }
}
