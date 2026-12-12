import Foundation
import XCTest
@testable import PoyoluSync

/// A small in-memory Sync server: token server + storage, encrypting records like Firefox does.
final class FakeSyncServer: @unchecked Sendable {
    let lock = NSLock()
    let accountKeys: SyncKeyBundle
    let collectionKeys = CollectionKeys(defaultKeys: .random(), collections: ["passwords": .random()])
    var collections: [String: [String: SyncRecord]] = [:]
    var clock: Double = 1_700_000_000

    init(account: FxAAccountState) throws {
        accountKeys = try account.syncKeyBundle()
        let keysPayload = try EncryptedPayload.encrypt(collectionKeys.cleartext(), with: accountKeys)
        collections["crypto"] = ["keys": SyncRecord(id: "keys", modified: clock, payload: keysPayload)]
    }

    func store(_ collection: String, _ object: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        let payload = try EncryptedPayload.encrypt(data, with: collectionKeys.keys(for: collection))
        lock.withLock {
            clock += 1
            collections[collection, default: [:]][object["id"] as! String] = SyncRecord(id: object["id"] as! String, modified: clock, payload: payload)
        }
    }

    func decrypted(_ collection: String, _ id: String) throws -> [String: Any]? {
        guard let record = lock.withLock({ collections[collection]?[id] }) else { return nil }
        return try JSONSerialization.jsonObject(with: record.payload.decrypt(with: collectionKeys.keys(for: collection))) as? [String: Any]
    }

    func bso(_ record: SyncRecord) -> [String: Any] {
        ["id": record.id, "modified": record.modified, "payload": record.payload.jsonString()]
    }

    func handle(_ request: HTTPRequest) throws -> HTTPResponse {
        let path = request.url.path
        if request.url.host == "api.accounts.firefox.com", path == "/v1/oauth/token" {
            return json(["access_token": "at", "expires_in": 3600])
        }
        if request.url.host == "token.services.mozilla.com" {
            XCTAssertEqual(request.headers["X-KeyID"], "1-abc")
            XCTAssertEqual(request.headers["Authorization"], "Bearer at")
            return json(["id": "hawk-id", "key": "hawk-key", "api_endpoint": "https://sync.example/1.5/123", "duration": 3600])
        }
        XCTAssertTrue(request.headers["Authorization"]?.hasPrefix("Hawk id=\"hawk-id\"") == true)
        let parts = path.split(separator: "/").map(String.init) // ["1.5","123","storage",coll,(id)]
        if parts.count == 4, parts[2] == "info", parts[3] == "collections" {
            return lock.withLock {
                json(collections.mapValues { $0.values.map(\.modified).max() ?? 0 })
            }
        }
        guard parts.count >= 4, parts[2] == "storage" else { return json([:], status: 404) }
        let collection = parts[3]
        return lock.withLock {
            if parts.count == 4, request.method == "POST" {
                let latest = collections[collection]?.values.map(\.modified).max() ?? 0
                if let since = request.headers["X-If-Unmodified-Since"].flatMap(Double.init), latest > since {
                    return HTTPResponse(status: 412)
                }
                let list = try! JSONSerialization.jsonObject(with: request.body!) as! [[String: Any]]
                clock += 1
                for object in list {
                    let id = object["id"] as! String
                    collections[collection, default: [:]][id] = SyncRecord(id: id, modified: clock,
                                                                           payload: try! EncryptedPayload.decode(object["payload"] as! String))
                }
                return HTTPResponse(status: 200, headers: ["X-Last-Modified": String(format: "%.2f", clock)],
                                    body: try! JSONSerialization.data(withJSONObject: ["modified": clock, "success": list.map { $0["id"]! }, "failed": [String: Any]()]))
            }
            if parts.count == 4 {
                return json((collections[collection] ?? [:]).values.sorted { $0.id < $1.id }.map(bso))
            }
            let id = parts[4]
            if request.method == "PUT" {
                if let since = request.headers["X-If-Unmodified-Since"].flatMap(Double.init),
                   let existing = collections[collection]?[id], existing.modified > since {
                    return HTTPResponse(status: 412)
                }
                let object = try! JSONSerialization.jsonObject(with: request.body!) as! [String: Any]
                clock += 1
                collections[collection, default: [:]][id] = SyncRecord(id: id, modified: clock,
                                                                       payload: try! EncryptedPayload.decode(object["payload"] as! String))
                return HTTPResponse(status: 200, headers: ["X-Last-Modified": String(format: "%.2f", clock)], body: Data(String(clock).utf8))
            }
            guard let record = collections[collection]?[id] else { return json([:], status: 404) }
            return json(bso(record))
        }
    }
}

final class SyncStorageTests: XCTestCase {
    func testCollectionKeysRoundTrip() throws {
        let keys = CollectionKeys(defaultKeys: .random(), collections: ["tabs": .random()])
        XCTAssertEqual(try CollectionKeys(cleartext: keys.cleartext()), keys)
        XCTAssertEqual(keys.keys(for: "tabs"), keys.collections["tabs"])
        XCTAssertEqual(keys.keys(for: "clients"), keys.defaultKeys)
    }

    func testFetchSnapshotReadsDevicesTabsAndSpaces() async throws {
        let account = makeAccount()
        let server = try FakeSyncServer(account: account)
        try server.store("clients", ["id": "pc", "name": "Arch PC", "type": "desktop"])
        try server.store("tabs", ["id": "pc", "clientName": "Arch PC", "tabs": [
            ["title": "Docs", "urlHistory": ["https://docs.example/a"], "lastUsed": 1_700_000_000],
            ["title": "News", "urlHistory": ["https://news.example/"], "lastUsed": 1_700_000_100],
            ["title": "About", "urlHistory": ["about:preferences"]],
        ]])
        try server.store("spaces", ["id": "layout", "kind": "layout", "data": ["spaces": ["s-work", "s-home"], "essentials": ["default": ["t-mail"]]]])
        try server.store("spaces", ["id": "s-work", "kind": "space", "data": ["uuid": "s-work", "name": "Work", "children": ["t-docs"]]])
        try server.store("spaces", ["id": "s-home", "kind": "space", "data": ["uuid": "s-home", "name": "Home", "children": []]])
        try server.store("spaces", ["id": "t-docs", "kind": "tab", "data": ["tabId": "t-docs", "url": "https://docs.example/a#x", "title": "Docs",
                                                                         "pinned": true, "essential": false, "workspaceUuid": "s-work"]])
        try server.store("spaces", ["id": "t-mail", "kind": "tab", "data": ["tabId": "t-mail", "url": "https://mail.example/", "title": "Mail",
                                                                         "pinned": true, "essential": true, "workspaceUuid": NSNull()]])
        let session = SyncSession(client: FxAClient(transport: MockTransport { try server.handle($0) }), account: account)
        let snapshot = try await session.fetchSnapshot()

        XCTAssertEqual(snapshot.devices.map(\.name), ["Arch PC"])
        XCTAssertEqual(snapshot.devices[0].tabs.map(\.url), ["https://docs.example/a", "https://news.example/"])
        XCTAssertEqual(snapshot.spaces.spaces.map(\.name), ["Work", "Home"])
        XCTAssertEqual(snapshot.spaces.essentials.map(\.title), ["Mail"])
        let groups = snapshot.groups(for: snapshot.devices[0])
        XCTAssertEqual(groups.spaces[0].openTabs.map(\.title), ["Docs"])
        XCTAssertEqual(groups.spaces[1].openTabs, [])
        XCTAssertEqual(groups.otherTabs.map(\.title), ["News"])
    }

    func testMissingKeysExplainsSetup() async throws {
        let account = makeAccount()
        let server = try FakeSyncServer(account: account)
        server.collections["crypto"] = [:]
        let session = SyncSession(client: FxAClient(transport: MockTransport { try server.handle($0) }), account: account)
        await XCTAssertThrowsErrorAsync(try await session.fetchSnapshot()) {
            XCTAssertEqual($0 as? SyncStorageError, .noCollectionKeys)
        }
    }

    func testConditionalWriteRefusesNewerServerRecord() async throws {
        let account = makeAccount()
        let server = try FakeSyncServer(account: account)
        let session = SyncSession(client: FxAClient(transport: MockTransport { try server.handle($0) }), account: account)
        let storage = try await session.storage()
        let keys = try await session.collectionKeys().keys(for: "passwords")
        let first = try await storage.putRecord("passwords", id: "a", payload: .encrypt(Data(#"{"id":"a"}"#.utf8), with: keys), ifUnmodifiedSince: nil)
        let second = try await storage.putRecord("passwords", id: "a", payload: .encrypt(Data(#"{"id":"a","v":2}"#.utf8), with: keys), ifUnmodifiedSince: first)
        XCTAssertGreaterThan(second, first)
        await XCTAssertThrowsErrorAsync(try await storage.putRecord("passwords", id: "a", payload: .encrypt(Data("{}".utf8), with: keys),
                                                                    ifUnmodifiedSince: first)) {
            XCTAssertEqual($0 as? SyncStorageError, .modifiedOnServer)
        }
    }

    func testSpacesParsingFoldersSplitsAndUnknownKinds() {
        let snapshot = ZenSpacesSnapshot.parse([
            ["id": "s1", "kind": "space", "data": ["uuid": "s1", "name": "Research", "children": ["f1", "sp1", "missing"]]],
            ["id": "f1", "kind": "folder", "data": ["folderId": "f1", "name": "Papers", "children": ["t1"], "workspaceUuid": "s1"]],
            ["id": "sp1", "kind": "split", "data": ["splitId": "sp1", "tabs": ["t2", "t3"], "workspaceUuid": "s1"]],
            ["id": "t1", "kind": "tab", "data": ["tabId": "t1", "url": "https://a.example/", "title": "A", "workspaceUuid": "s1", "folderId": "f1", "pinned": true]],
            ["id": "t2", "kind": "tab", "data": ["tabId": "t2", "url": "https://b.example/", "title": "", "staticLabel": "Bee", "workspaceUuid": "s1", "pinned": true]],
            ["id": "t3", "kind": "tab", "data": ["tabId": "t3", "url": "file:///etc/passwd", "title": "Local", "workspaceUuid": "s1"]],
            ["id": "t4", "kind": "tab", "data": ["tabId": "t4", "url": "https://d.example/", "title": "D", "workspaceUuid": "s1"]],
            ["id": "x", "kind": "something-new", "data": [:]],
        ])
        XCTAssertEqual(snapshot.spaces.count, 1)
        XCTAssertEqual(snapshot.spaces[0].tabs.map(\.title), ["A", "Bee", "D"])
        XCTAssertEqual(snapshot.spaces[0].tabs[0].folderName, "Papers")
        XCTAssertTrue(snapshot.essentials.isEmpty)
    }

    func testAmbiguousURLStaysUnderDevice() {
        let shared = ZenTab(id: "x", url: "https://same.example/", title: "Same", spaceID: nil, isEssential: false, isPinned: true)
        var other = shared
        other.id = "y"
        let snapshot = ZenSpacesSnapshot(spaces: [ZenSpace(id: "a", name: "A", icon: nil, tabs: [shared]),
                                                  ZenSpace(id: "b", name: "B", icon: nil, tabs: [other])])
        let device = SyncedDevice(id: "pc", name: "PC", type: "desktop", modified: Date(),
                                  tabs: [RemoteTab(title: "Same", url: "https://same.example/")])
        let groups = DeviceTabGroups.group(device, spaces: snapshot)
        XCTAssertTrue(groups.spaces.allSatisfy { $0.openTabs.isEmpty })
        XCTAssertEqual(groups.otherTabs.count, 1)
    }
}
