import XCTest
@testable import PoyoluCore

@available(macOS 14, *)
final class TabIslandTests: XCTestCase {
    func testLargeUndoKeepsOrderSelectionAndCollapsedMembership() async throws {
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
            spaces.group(ids, in: space, name: "  Research  ")
            let island = try XCTUnwrap(spaces.islands(in: space).first)
            XCTAssertEqual(island.name, "Research")
            spaces.toggleIsland(island.id)
            let saved = ProfileSpaces(defaults: defaults)
            saved.reconcile(store, profiles: profiles)
            XCTAssertTrue(try XCTUnwrap(saved.islands(in: space).first).collapsed)
            let batch = try XCTUnwrap(TabCloseBatch(closing: ids, in: store, profileID: nil, spaceID: space,
                assignment: saved.assignment, pinned: [], islands: saved.islands(in: space)))
            store.closeBatch(batch, assignment: saved.assignment)
            saved.reconcile(store, profiles: profiles)
            XCTAssertTrue(saved.islands(in: space).isEmpty)
            XCTAssertEqual(store.tabs.count, 1)
            XCTAssertNil(store.selected?.url)
            XCTAssertFalse(store.undoBatch(batch, profileID: UUID(), assignment: saved.assignment))
            XCTAssertTrue(store.undoBatch(batch, profileID: nil, assignment: saved.assignment))
            saved.restoreMembership(batch, store: store)
            saved.reconcile(store, profiles: profiles)
            XCTAssertEqual(store.tabs, pages)
            XCTAssertEqual(store.selectedID, pages[9].id)
            XCTAssertEqual(saved.islands(in: space), batch.islands)
            XCTAssertFalse(store.undoBatch(batch, profileID: nil, assignment: saved.assignment))
            let layout = TabIslandLayout(tabs: Array(pages.reversed()), islands: batch.islands)
            XCTAssertEqual(layout.sections.first?.tabs, Array(pages.reversed()))
            XCTAssertEqual(TabIslandLayout(tabs: pages, islands: []).loose, pages)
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
            assignment: locations, pinned: [pinned.id], islands: []))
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
            assignment: locations, pinned: [], islands: []))
        store.closePrivateSelection(ids)
        XCTAssertTrue(store.selected?.isPrivate == true)
        XCTAssertNil(store.selected?.url)
        XCTAssertNil(store.tab(secret.id))
        XCTAssertEqual(store.tabs(in: .normal).count, 6)
    }

    func testMovesRegroupPinAndProfileBoundaries() async throws {
        try await MainActor.run {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let spaces = ProfileSpaces(defaults: defaults)
            var profiles = SignInProfiles()
            let work = try XCTUnwrap(profiles.add("Office"))
            let start = spaces.currentID
            let dest = spaces.addSpace(named: "Media").id
            var store = TabStore()
            let url = URL(string: "https://example.org")
            let a = store.open(url: url, mode: .normal).id
            let b = store.open(url: url, mode: .normal).id
            let c = store.open(url: url, mode: .normal).id
            let privateID = store.open(url: url, mode: .private).id
            let other = store.open(url: url, mode: .normal, profileID: work).id
            spaces.reconcile(store, profiles: profiles)
            spaces.group([a,b,privateID,other], in: start, name: "One")
            let island = try XCTUnwrap(spaces.islands(in: start).first)
            XCTAssertEqual(island.members, [a,b])
            spaces.group([a,c], in: start, name: "Two")
            spaces.group([c], in: start, name: "", addingTo: island.id)
            XCTAssertEqual(spaces.islands(in: start).map(\.members), [[b,c], [a]])
            spaces.moveSelection([b,c], from: start, to: dest)
            XCTAssertEqual(spaces.islands(in: dest).first?.id, island.id)
            spaces.moveSelection([b], from: dest, to: start)
            XCTAssertEqual(spaces.islands(in: dest).first?.members, [c])
            spaces.remove(dest)
            XCTAssertEqual(spaces.islands(in: start).count, 2)
            spaces.ungroup([c], in: start)
            XCTAssertEqual(spaces.islands(in: start).count, 1)
            profiles.prefer(work)
            spaces.reconcile(store, profiles: profiles)
            XCTAssertTrue(spaces.islands(in: start).isEmpty)
            spaces.group([a,other], in: spaces.currentID, name: "Work")
            XCTAssertEqual(spaces.islands(in: spaces.currentID).first?.members, [other])
            XCTAssertEqual(store.tabs.count, 5)
        }
    }

    func testUndoDoesNotDeleteNavigatedFallback() throws {
        let space = UUID()
        var store = TabStore()
        let a = store.open(url: URL(string: "https://first.example"), mode: .normal)
        var locations = [a.id: space]
        let batch = try XCTUnwrap(TabCloseBatch(closing: [a.id], in: store, profileID: nil, spaceID: space,
            assignment: locations, pinned: [], islands: []))
        store.closeBatch(batch, assignment: locations)
        let next = try XCTUnwrap(store.selectedID)
        locations[next] = space
        store.update(next, url: URL(string: "https://new.example"), title: "New")
        XCTAssertTrue(store.undoBatch(batch, profileID: nil, assignment: locations))
        XCTAssertEqual(store.tabs.map(\.id), [a.id, next])
        XCTAssertEqual(store.tab(next)?.title, "New")
    }
}
