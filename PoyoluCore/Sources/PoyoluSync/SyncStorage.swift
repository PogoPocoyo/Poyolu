import Foundation

// MARK: - Token server

/// Credentials for the Sync storage server, from the token server.
public struct SyncToken: Codable, Equatable, Sendable {
    public var id: String
    public var key: String
    public var endpoint: URL
    public var expiresAt: Date

    public init(id: String, key: String, endpoint: URL, expiresAt: Date) {
        self.id = id
        self.key = key
        self.endpoint = endpoint
        self.expiresAt = expiresAt
    }

    public var credentials: HawkCredentials { HawkCredentials(id: id, key: key) }
}

extension FxAClient {
    /// Trades an OAuth access token (with the oldsync scope) for storage credentials.
    public func syncToken(accessToken: String, account: FxAAccountState, now: Date = Date()) async throws -> SyncToken {
        var request = try jsonRequest("GET", config.tokenServerURL, bearer: accessToken)
        request.headers["X-KeyID"] = account.syncKeyID
        let object = try jsonObject(try checked(await transport.send(request)).body, "token server")
        guard let id = object["id"] as? String, let key = object["key"] as? String,
              let endpointString = object["api_endpoint"] as? String, let endpoint = URL(string: endpointString)
        else { throw FxAError.invalidResponse("token server") }
        let duration = object["duration"] as? Double ?? 300
        return SyncToken(id: id, key: key, endpoint: endpoint, expiresAt: now.addingTimeInterval(duration - 30))
    }
}

// MARK: - Records

/// A Sync record as stored on the server (a "BSO").
public struct SyncRecord: Equatable, Sendable {
    public var id: String
    /// Server modification time, seconds since 1970.
    public var modified: Double
    public var payload: EncryptedPayload

    public init(id: String, modified: Double, payload: EncryptedPayload) {
        self.id = id
        self.modified = modified
        self.payload = payload
    }
}

/// The per-collection keys stored (encrypted with the account key) in crypto/keys.
public struct CollectionKeys: Equatable, Sendable {
    public var defaultKeys: SyncKeyBundle
    public var collections: [String: SyncKeyBundle]

    public init(defaultKeys: SyncKeyBundle, collections: [String: SyncKeyBundle] = [:]) {
        self.defaultKeys = defaultKeys
        self.collections = collections
    }

    public func keys(for collection: String) -> SyncKeyBundle {
        collections[collection] ?? defaultKeys
    }

    public init(cleartext: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: cleartext) as? [String: Any],
              let defaults = object["default"] as? [String] else { throw SyncCryptoError.malformed("crypto/keys") }
        self.defaultKeys = try SyncKeyBundle(base64Pair: defaults)
        var collections: [String: SyncKeyBundle] = [:]
        for (name, pair) in object["collections"] as? [String: [String]] ?? [:] {
            collections[name] = try SyncKeyBundle(base64Pair: pair)
        }
        self.collections = collections
    }

    public func cleartext() -> Data {
        let object: [String: Any] = [
            "id": "keys", "collection": "crypto",
            "default": defaultKeys.base64Pair,
            "collections": collections.mapValues(\.base64Pair),
        ]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }
}

public enum SyncStorageError: Error, Equatable, CustomStringConvertible {
    case noCollectionKeys
    /// X-If-Unmodified-Since failed: someone else changed the record first.
    case modifiedOnServer
    case server(status: Int)

    public var description: String {
        switch self {
        case .noCollectionKeys: return "Sync isn't set up on this account yet. Sign in to Sync in Zen first."
        case .modifiedOnServer: return "Another device changed this first."
        case .server(let status): return "The Sync server returned an error (\(status))."
        }
    }
}

// MARK: - Storage client

/// Reads and writes encrypted records on the Sync storage server.
public struct SyncStorageClient: Sendable {
    public let token: SyncToken
    public let transport: HTTPTransport

    public init(token: SyncToken, transport: HTTPTransport) {
        self.token = token
        self.transport = transport
    }

    func url(_ path: String, query: [URLQueryItem] = []) -> URL {
        var components = URLComponents(url: token.endpoint.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        return components.url!
    }

    func send(_ method: String, _ url: URL, body: Data? = nil, headers extra: [String: String] = [:]) async throws -> HTTPResponse {
        var headers = ["Accept": "application/json"].merging(extra) { $1 }
        var hash: String?
        if let body {
            headers["Content-Type"] = "application/json"
            hash = Hawk.payloadHash(contentType: "application/json", body: body)
        }
        headers["Authorization"] = Hawk.header(credentials: token.credentials, method: method, url: url, payloadHash: hash)
        let response = try await transport.send(HTTPRequest(method: method, url: url, headers: headers, body: body))
        if response.status == 412 { throw SyncStorageError.modifiedOnServer }
        guard (200..<300).contains(response.status) || response.status == 404 else {
            throw SyncStorageError.server(status: response.status)
        }
        return response
    }

    static func record(from object: [String: Any]) -> SyncRecord? {
        guard let id = object["id"] as? String, let payloadString = object["payload"] as? String,
              let payload = try? EncryptedPayload.decode(payloadString) else { return nil }
        return SyncRecord(id: id, modified: (object["modified"] as? Double) ?? 0, payload: payload)
    }

    /// Last-modified times of every collection.
    public func collectionTimestamps() async throws -> [String: Double] {
        let response = try await send("GET", url("info/collections"))
        if response.status == 404 { return [:] }
        return (try? JSONSerialization.jsonObject(with: response.body) as? [String: Double]) ?? [:]
    }

    public func fetchRecord(_ collection: String, id: String) async throws -> SyncRecord? {
        let response = try await send("GET", url("storage/\(collection)/\(id)"))
        guard response.status != 404, let object = try? jsonObject(response.body, "record") else { return nil }
        return Self.record(from: object)
    }

    public func fetchCollection(_ collection: String, limit: Int = 5000) async throws -> [SyncRecord] {
        let response = try await send("GET", url("storage/\(collection)", query: [
            URLQueryItem(name: "full", value: "1"), URLQueryItem(name: "limit", value: String(limit)),
        ]))
        guard response.status != 404,
              let list = try? JSONSerialization.jsonObject(with: response.body) as? [[String: Any]] else { return [] }
        return list.compactMap(Self.record(from:))
    }

    /// Writes one record. With `ifUnmodifiedSince`, the server refuses the
    /// write (SyncStorageError.modifiedOnServer) if the record changed after
    /// that time, so newer edits elsewhere are never silently overwritten.
    @discardableResult
    public func putRecord(_ collection: String, id: String, payload: EncryptedPayload,
                          ifUnmodifiedSince: Double?) async throws -> Double {
        let object: [String: Any] = ["id": id, "payload": payload.jsonString()]
        let body = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        var headers: [String: String] = [:]
        if let ifUnmodifiedSince { headers["X-If-Unmodified-Since"] = String(format: "%.2f", ifUnmodifiedSince) }
        let response = try await send("PUT", url("storage/\(collection)/\(id)"), body: body, headers: headers)
        if let modified = response.header("X-Last-Modified").flatMap(Double.init) { return modified }
        return Double(String(decoding: response.body, as: UTF8.self)) ?? 0
    }

    /// Writes several records in one request, only if nothing in the
    /// collection changed after `ifUnmodifiedSince`. Returns the
    /// collection's new time. Throws if the server took only some of them.
    @discardableResult
    public func postRecords(_ collection: String, _ records: [(id: String, payload: EncryptedPayload)],
                            ifUnmodifiedSince: Double?) async throws -> Double {
        let list = records.map { ["id": $0.id, "payload": $0.payload.jsonString()] }
        let body = try JSONSerialization.data(withJSONObject: list, options: [.sortedKeys])
        var headers: [String: String] = [:]
        if let ifUnmodifiedSince { headers["X-If-Unmodified-Since"] = String(format: "%.2f", ifUnmodifiedSince) }
        let response = try await send("POST", url("storage/\(collection)"), body: body, headers: headers)
        let object = (try? JSONSerialization.jsonObject(with: response.body) as? [String: Any]) ?? [:]
        if let failed = object["failed"] as? [String: Any], !failed.isEmpty {
            throw SyncStorageError.server(status: 400)
        }
        if let modified = response.header("X-Last-Modified").flatMap(Double.init) { return modified }
        return (object["modified"] as? Double) ?? 0
    }

    public func collectionKeys(account: SyncKeyBundle) async throws -> CollectionKeys {
        guard let record = try await fetchRecord("crypto", id: "keys") else { throw SyncStorageError.noCollectionKeys }
        return try CollectionKeys(cleartext: record.payload.decrypt(with: account))
    }
}

/// Decrypts records of one collection, skipping (rather than failing on)
/// records that don't decrypt or parse, and tombstones.
public func decryptRecords(_ records: [SyncRecord], keys: SyncKeyBundle) -> [(record: SyncRecord, object: [String: Any])] {
    records.compactMap { record in
        guard let data = try? record.payload.decrypt(with: keys),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["deleted"] as? Bool != true
        else { return nil }
        return (record, object)
    }
}
