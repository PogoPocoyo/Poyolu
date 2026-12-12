import Foundation
import XCTest
@testable import PoyoluSync

final class TwoWaySyncTests: XCTestCase {
    func folder(_ id: String, _ title: String, parent: String = "places", _ children: [String]) -> BookmarkNode {
        BookmarkNode(id: id, kind: .folder, title: title, parentID: parent, children: children)
    }

    func mark(_ id: String, _ title: String, parent: String, url: String? = nil) -> BookmarkNode {
        BookmarkNode(id: id, kind: .bookmark, title: title, url: url ?? "https://\(id).example/", parentID: parent)
    }

    func tree(_ nodes: [BookmarkNode]) -> [String: BookmarkNode] {
        Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
    }

    var base: [String: BookmarkNode] {
        tree([folder("toolbar", "Bookmarks Toolbar", ["f1", "b1"]),
              folder("unfiled", "Other Bookmarks", []),
              folder("f1", "Work", parent: "toolbar", ["b2"]),
              mark("b1", "One", parent: "toolbar"),
              mark("b2", "Two", parent: "f1")])
    }

    func testNothingChangedUploadsNothing() {
        let result = BookmarkMerge.merge(local: base, changed: [], deleted: [], server: base, mirror: base)
        XCTAssertEqual(result.merged, base)
        XCTAssertEqual(result.upload, [])
        XCTAssertEqual(result.tombstones, [])
    }

    func testLocalAddUploadsItAndItsFolder() {
        var local = base
        local["b3"] = mark("b3", "Three", parent: "f1")
        local["f1"]?.children.append("b3")
        let result = BookmarkMerge.merge(local: local, changed: ["b3", "f1"], deleted: [], server: base, mirror: base)
        XCTAssertEqual(Set(result.upload.map(\.id)), ["b3", "f1"])
        XCTAssertEqual(result.merged["f1"]?.children, ["b2", "b3"])
    }

    func testAddedHereIntoFolderListsItEvenIfFolderNotMarked() {
        var local = base
        local["b3"] = mark("b3", "Three", parent: "f1")
        let result = BookmarkMerge.merge(local: local, changed: ["b3"], deleted: [], server: base, mirror: base)
        XCTAssertEqual(result.merged["f1"]?.children, ["b2", "b3"])
        XCTAssertEqual(Set(result.upload.map(\.id)), ["b3", "f1"])
    }

    func testServerChangesComeDown() {
        var server = base
        server["b1"]?.title = "Renamed in Zen"
        server["b4"] = mark("b4", "Four", parent: "unfiled")
        server["unfiled"]?.children = ["b4"]
        let result = BookmarkMerge.merge(local: base, changed: [], deleted: [], server: server, mirror: base)
        XCTAssertEqual(result.merged, server)
        XCTAssertEqual(result.upload, [])
    }

    func testConflictServerWins() {
        var local = base, server = base
        local["b1"]?.title = "Mine"
        server["b1"]?.title = "Zen's"
        let result = BookmarkMerge.merge(local: local, changed: ["b1"], deleted: [], server: server, mirror: base)
        XCTAssertEqual(result.merged["b1"]?.title, "Zen's")
        XCTAssertEqual(result.upload, [])
    }

    func testLocalDeleteSendsTombstoneAndFixesFolder() {
        var local = base
        local["b2"] = nil
        local["f1"]?.children = []
        let result = BookmarkMerge.merge(local: local, changed: ["f1"], deleted: ["b2"], server: base, mirror: base)
        XCTAssertEqual(result.tombstones, ["b2"])
        XCTAssertNil(result.merged["b2"])
        XCTAssertEqual(result.merged["f1"]?.children, [])
        XCTAssertEqual(result.upload.map(\.id), ["f1"])
        let records = BookmarkNode.records(for: result)
        XCTAssertEqual(records.last?["deleted"] as? Bool, true)
        XCTAssertEqual(records.first?["parentName"] as? String, "Bookmarks Toolbar")
    }

    func testDeletedHereButEditedInZenIsKept() {
        var local = base, server = base
        local["b1"] = nil
        server["b1"]?.title = "Edited in Zen"
        let result = BookmarkMerge.merge(local: local, changed: [], deleted: ["b1"], server: server, mirror: base)
        XCTAssertEqual(result.merged["b1"]?.title, "Edited in Zen")
        XCTAssertEqual(result.tombstones, [])
    }

    func testFolderDeletedInZenMovesLocalAdditionToOther() {
        var local = base, server = base
        local["b3"] = mark("b3", "New here", parent: "f1")
        server["f1"] = nil
        server["b2"] = nil
        server["toolbar"]?.children = ["b1"]
        let result = BookmarkMerge.merge(local: local, changed: ["b3"], deleted: [], server: server, mirror: base)
        XCTAssertNil(result.merged["f1"])
        XCTAssertEqual(result.merged["b3"]?.parentID, "unfiled")
        XCTAssertEqual(result.merged["unfiled"]?.children, ["b3"])
        XCTAssertTrue(result.upload.contains { $0.id == "unfiled" })
    }

    func testUnknownChildrenAreKept() {
        var server = base
        server["toolbar"]?.children = ["f1", "unseen", "b1"]
        var local = server
        local["b1"]?.title = "Edited"
        let result = BookmarkMerge.merge(local: local, changed: ["b1"], deleted: [], server: server, mirror: server)
        XCTAssertEqual(result.merged["toolbar"]?.children, ["f1", "unseen", "b1"])
        XCTAssertEqual(result.upload.map(\.id), ["b1"])
    }

    func testRootsAreNeverTombstoned() {
        let result = BookmarkMerge.merge(local: base, changed: [], deleted: ["toolbar"], server: base, mirror: base)
        XCTAssertEqual(result.tombstones, [])
    }

    func testCleartextKeepsUnknownFields() throws {
        let nodes = BookmarkNode.parse([["id": "b1", "type": "bookmark", "title": "One", "bmkUri": "https://one/",
                                         "parentid": "toolbar", "tags": ["x"], "keyword": "k", "dateAdded": 5]])
        var node = try XCTUnwrap(nodes["b1"])
        node.title = "Uno"
        let object = node.cleartext(parentName: "Bookmarks Toolbar")
        XCTAssertEqual(object["title"] as? String, "Uno")
        XCTAssertEqual(object["keyword"] as? String, "k")
        XCTAssertEqual(object["tags"] as? [String], ["x"])
        XCTAssertEqual(object["dateAdded"] as? Int, 5)
        XCTAssertEqual(BookmarkNode.newID().count, 12)
    }

    // MARK: Essentials

    func e(_ id: String, _ url: String, _ title: String = "") -> ZenEssential {
        ZenEssential(id: id, url: url, title: title)
    }

    func testEssentialsBothWays() {
        let mirror = [e("a", "https://a/"), e("b", "https://b/")]
        // Zen: removed b, added c. Here: added d.
        let server = [e("a", "https://a/"), e("c", "https://c/")]
        let local = [e("a", "https://a/"), e("b", "https://b/"), e("d", "https://d/")]
        let result = EssentialsMerge.merge(local: local, server: server, mirror: mirror)
        XCTAssertEqual(result.addHere.map(\.id), ["c"])
        XCTAssertEqual(result.removeHere, ["b"])
        XCTAssertEqual(result.upload.map(\.id), ["d"])
        XCTAssertEqual(result.removeThere, [])
        XCTAssertEqual(result.mirror.map(\.id), ["a", "c", "d"])
    }

    func testEssentialRemovedHereIsRemovedInZen() {
        let both = [e("a", "https://a/"), e("b", "https://b/")]
        let result = EssentialsMerge.merge(local: [e("a", "https://a/")], server: both, mirror: both)
        XCTAssertEqual(result.removeThere, ["b"])
        XCTAssertEqual(result.mirror.map(\.id), ["a"])
    }

    func testEssentialsParseOrderAndLayout() {
        let (essentials, layout) = ZenEssential.parse([
            ["id": "layout", "kind": "layout", "data": ["spaces": ["s1"], "essentials": ["default": ["t2", "t1"]]]],
            ["id": "t1", "kind": "tab", "data": ["tabId": "t1", "url": "https://one/", "title": "One", "essential": true]],
            ["id": "t2", "kind": "tab", "data": ["tabId": "t2", "url": "https://two/", "title": "Two", "essential": true]],
            ["id": "t3", "kind": "tab", "data": ["tabId": "t3", "url": "https://three/", "essential": false]],
        ])
        XCTAssertEqual(essentials.map(\.id), ["t2", "t1"])
        let updated = ZenEssential.layout(layout, adding: ["t9"], removing: ["t2"])
        let data = updated["data"] as? [String: Any]
        XCTAssertEqual((data?["essentials"] as? [String: [String]])?["default"], ["t1", "t9"])
        XCTAssertEqual(data?["spaces"] as? [String], ["s1"])
        let record = e("t9", "https://nine/", "Nine").cleartext()
        XCTAssertEqual(record["kind"] as? String, "tab")
        XCTAssertEqual((record["data"] as? [String: Any])?["essential"] as? Bool, true)
        XCTAssertTrue((record["data"] as? [String: Any])?["workspaceUuid"] is NSNull)
    }

    // MARK: Round trip through the fake server

    func testWriteBookmarksAndEssentialsRoundTrip() async throws {
        let account = makeAccount()
        let server = try FakeSyncServer(account: account)
        try server.store("bookmarks", ["id": "toolbar", "type": "folder", "parentid": "places", "title": "", "children": ["b1"]])
        try server.store("bookmarks", ["id": "b1", "type": "bookmark", "parentid": "toolbar", "title": "One", "bmkUri": "https://one/"])
        try server.store("spaces", ["id": "layout", "kind": "layout", "data": ["spaces": ["s1"], "essentials": ["default": ["t1"]]]])
        try server.store("spaces", ["id": "t1", "kind": "tab", "data": ["tabId": "t1", "url": "https://mail/", "title": "Mail", "essential": true]])
        let session = SyncSession(client: FxAClient(transport: MockTransport { try server.handle($0) }), account: account)

        let bookmarks = try await session.fetchBookmarks()
        XCTAssertEqual(bookmarks.nodes["b1"]?.title, "One")
        var local = bookmarks.nodes
        local["b2"] = mark("b2", "Two", parent: "toolbar")
        let merge = BookmarkMerge.merge(local: local, changed: ["b2"], deleted: ["b1"], server: bookmarks.nodes, mirror: bookmarks.nodes)
        let after = try await session.writeBookmarks(merge, since: bookmarks.modified)
        XCTAssertGreaterThan(after, bookmarks.modified)
        XCTAssertEqual(try server.decrypted("bookmarks", "toolbar")?["children"] as? [String], ["b2"])
        XCTAssertEqual(try server.decrypted("bookmarks", "b1")?["deleted"] as? Bool, true)
        let again = try await session.fetchBookmarks()
        XCTAssertEqual(Set(again.nodes.keys), ["toolbar", "b2"])

        let essentials = try await session.fetchEssentials()
        XCTAssertEqual(essentials.essentials.map(\.id), ["t1"])
        let result = EssentialsMerge.merge(local: [e("p1", "https://new/", "New")], server: essentials.essentials,
                                           mirror: essentials.essentials)
        _ = try await session.writeEssentials(result, layout: essentials.layout, since: essentials.modified)
        let layout = try server.decrypted("spaces", "layout")?["data"] as? [String: Any]
        XCTAssertEqual((layout?["essentials"] as? [String: [String]])?["default"], ["p1"])
        XCTAssertEqual(try server.decrypted("spaces", "t1")?["deleted"] as? Bool, true)
        let refetched = try await session.fetchEssentials()
        XCTAssertEqual(refetched.essentials.map(\.url), ["https://new/"])
    }

    func testWriteRefusedWhenZenWroteFirst() async throws {
        let account = makeAccount()
        let server = try FakeSyncServer(account: account)
        try server.store("bookmarks", ["id": "toolbar", "type": "folder", "parentid": "places", "children": [String]()])
        let session = SyncSession(client: FxAClient(transport: MockTransport { try server.handle($0) }), account: account)
        let fetched = try await session.fetchBookmarks()
        try server.store("bookmarks", ["id": "toolbar", "type": "folder", "parentid": "places", "children": ["zen"]])
        var local = fetched.nodes
        local["b"] = mark("b", "B", parent: "toolbar")
        let merge = BookmarkMerge.merge(local: local, changed: ["b"], deleted: [], server: fetched.nodes, mirror: fetched.nodes)
        await XCTAssertThrowsErrorAsync(try await session.writeBookmarks(merge, since: fetched.modified)) {
            XCTAssertEqual($0 as? SyncStorageError, .modifiedOnServer)
        }
    }
}
