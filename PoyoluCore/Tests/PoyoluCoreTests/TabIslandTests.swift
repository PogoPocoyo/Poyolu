import XCTest
@testable import PoyoluCore

@available(macOS 14, *)
final class BulkCloseTests: XCTestCase {
    func testLargeUndoKeepsOrderSelection() async throws {
        try await MainActor.run {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let spaces = ProfileSpaces(defaults: defaults)
            let profiles = SignInProfiles()
            let space = spaces.currentID
            var store = TabStore()
            let pages = (0..<25).map { store.open(url: URL(string: "https://example.org/\($0)"), mode: .normal) }
            let ids = Set(pages.map(\.id))
            store.select(pages[9].id)
            spaces.reconcile(store, profiles: profiles)
            // A legacy collapsed group must never hide pages after upgrading.
            let key = "poyolu.spaces.v1"
            let data = try XCTUnwrap(defaults.data(forKey: key))
            var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let group: [String: Any] = ["id": UUID().uuidString, "name": "Research",
                "spaceID": space.uuidString, "members": ids.map { $0.uuidString }, "collapsed": true]
            legacy["islands"] = [group]
            defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: key)
            let saved = ProfileSpaces(defaults: defaults)
            XCTAssertEqual(saved.assignment, spaces.assignment)
            XCTAssertEqual(saved.currentID, space)
            saved.reconcile(store, profiles: profiles)
            let batch = try XCTUnwrap(TabCloseBatch(closing: ids, in: store, profileID: nil, spaceID: space,
                assignment: saved.assignment, pinned: []))
            store.closeBatch(batch, assignment: saved.assignment)
            saved.reconcile(store, profiles: profiles)
            XCTAssertEqual(store.tabs.count, 1)
            XCTAssertNil(store.selected?.url)
            XCTAssertFalse(store.undoBatch(batch, profileID: UUID(), assignment: saved.assignment))
            XCTAssertTrue(store.undoBatch(batch, profileID: nil, assignment: saved.assignment))
            saved.restoreMembership(batch, store: store)
            saved.reconcile(store, profiles: profiles)
            XCTAssertEqual(store.tabs, pages)
            XCTAssertEqual(store.selectedID, pages[9].id)
            XCTAssertFalse(store.undoBatch(batch, profileID: nil, assignment: saved.assignment))
        }
    }

    func testMixedSelectionFiltersPinsPrivateOtherSpacesAndProfiles() throws {
        let url = URL(string: "https://example.org/")
        let space = UUID()
        var store = TabStore()
        let pinned = store.open(url: url, mode: .normal)
        let a = store.open(url: url, mode: .normal)
        let other = store.open(url: url, mode: .normal, profileID: UUID())
        let secret = store.open(url: url, mode: .private)
        let elsewhere = store.open(url: url, mode: .normal)
        let b = store.open(url: url, mode: .normal)
        let ids = Set(store.tabs.map(\.id))
        let old = store.tabs
        let locations = [pinned.id: space, a.id: space, b.id: space, other.id: space, elsewhere.id: UUID()]
        let batch = try XCTUnwrap(TabCloseBatch(closing: ids, in: store, profileID: nil, spaceID: space,
            assignment: locations, pinned: [pinned.id]))
        XCTAssertEqual(batch.pages, [a, b])
        store.closeBatch(batch, assignment: locations)
        XCTAssertEqual(store.tabs, [pinned, other, secret, elsewhere])
        XCTAssertEqual(store.selectedID, pinned.id)
        let later = store.open(url: url, mode: .normal)
        XCTAssertTrue(store.undoBatch(batch, profileID: nil, assignment: locations))
        XCTAssertEqual(store.tabs, old + [later])
        XCTAssertEqual(store.selectedID, b.id)
        store.select(secret.id)
        XCTAssertNil(TabCloseBatch(closing: ids, in: store, profileID: nil, spaceID: space,
            assignment: locations, pinned: []))
        store.closePrivateSelection(ids)
        XCTAssertTrue(store.selected?.isPrivate == true)
        XCTAssertNil(store.selected?.url)
        XCTAssertNil(store.tab(secret.id))
        XCTAssertEqual(store.tabs(in: .normal).count, 6)
    }

    func testUndoDoesNotDeleteNavigatedFallback() throws {
        let space = UUID()
        var store = TabStore()
        let a = store.open(url: URL(string: "https://first.example"), mode: .normal)
        var locations = [a.id: space]
        let batch = try XCTUnwrap(TabCloseBatch(closing: [a.id], in: store, profileID: nil, spaceID: space,
            assignment: locations, pinned: []))
        store.closeBatch(batch, assignment: locations)
        let next = try XCTUnwrap(store.selectedID)
        locations[next] = space
        store.update(next, url: URL(string: "https://new.example"), title: "New")
        XCTAssertTrue(store.undoBatch(batch, profileID: nil, assignment: locations))
        XCTAssertEqual(store.tabs.map(\.id), [a.id, next])
        XCTAssertEqual(store.tab(next)?.title, "New")
    }
}
