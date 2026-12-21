import XCTest
@testable import PoyoluCore

final class TabInteractionTests: XCTestCase {
    func testSwipeDuringExitAndLateCompletion() {
        let a = UUID(), b = UUID(), c = UUID()
        var swipes = TabSwipes()
        swipes.drag(a, by: 160)
        swipes.end(a, exit: 390)
        swipes.drag(b, by: -175)
        XCTAssertEqual(swipes.active, b)
        XCTAssertEqual(swipes.offset(a), 390)
        swipes.drag(a, by: 5)
        swipes.end(a)
        XCTAssertEqual(swipes.offset(b), -175)
        swipes.end(b, exit: -390)
        XCTAssertTrue(swipes.exiting(a) && swipes.exiting(b))
        swipes.drag(c, by: 60)
        swipes.finishExit(b)
        swipes.finishExit(a)
        XCTAssertEqual(swipes.active, c)
        XCTAssertEqual(swipes.offset(c), 60)
        swipes.end(c)
        XCTAssertEqual(swipes.offset(c), 0)
        XCTAssertFalse(swipes.exiting(c))
    }

    @available(macOS 14, *)
    func testHoldTapPreviewCancelAndDrop() async throws {
        try await MainActor.run {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let spaces = ProfileSpaces(defaults: defaults)
            let source = spaces.currentID
            let target = try XCTUnwrap(spaces.spaces.first { $0.id != source }).id
            let destinations: Set<UUID> = [source, target]
            var tabs = TabStore()
            let pages = (0..<5).map { tabs.open(url: URL(string: "https://example.org/\($0)"), mode: .normal) }
            let ids = pages.map(\.id)
            let pinned = ids[1]
            let secret = tabs.open(url: URL(string: "https://example.net/"), mode: .private)
            spaces.reconcile(tabs, profiles: SignInProfiles())
            let eligible = Set(ids).subtracting([pinned])
            spaces.group([ids[0], ids[4]], in: source, name: "Whole")
            spaces.group([ids[2], ids[3]], in: source, name: "Partial")
            let original = spaces.assignment
            let originalTabs = tabs
            var lift = TabLiftSelection(anchor: ids[4], source: source)
            for id in [pinned, secret.id, ids[4], ids[3], ids[0], ids[2], ids[3]] {
                lift.tapCard(id, eligible: eligible)
            }
            XCTAssertEqual(lift.ids, [ids[4], ids[0], ids[2]])
            XCTAssertNil(lift.dropTarget(hover: nil, insideGrid: true, spaces: destinations, eligible: eligible))
            lift.tapSpace(target)
            XCTAssertNil(lift.dropTarget(hover: nil, insideGrid: false, spaces: destinations, eligible: eligible))
            XCTAssertNil(lift.dropTarget(hover: nil, insideGrid: true, spaces: [source], eligible: eligible))
            XCTAssertNil(lift.dropTarget(hover: nil, insideGrid: true, spaces: destinations,
                                         eligible: eligible.subtracting([ids[0]])))
            lift.tapSpace(source)
            XCTAssertNil(lift.dropTarget(hover: nil, insideGrid: true, spaces: destinations, eligible: eligible))
            XCTAssertEqual(spaces.assignment, original)
            XCTAssertEqual(tabs, originalTabs)

            lift.tapSpace(target)
            let drop = try XCTUnwrap(lift.dropTarget(hover: nil, insideGrid: true,
                                                    spaces: destinations, eligible: eligible))
            spaces.moveSelection(lift.ids, from: source, to: drop)
            XCTAssertEqual(tabs, originalTabs)
            XCTAssertEqual(tabs.tabs.filter { spaces.assignment[$0.id] == target }.map(\.id), [ids[0], ids[2], ids[4]])
            XCTAssertEqual(spaces.assignment[pinned], source)
            XCTAssertNil(spaces.assignment[secret.id])
            XCTAssertEqual(spaces.islands(in: target).first?.members, [ids[0], ids[4]])
            XCTAssertEqual(spaces.islands(in: source).first?.members, [ids[3]])
        }
    }

    func testPrivateSharingDefaultsMigrationAndPersistentExceptions() throws {
        let old = Data(#"{"lockPrivateTabs":true}"#.utf8)
        var settings = try JSONDecoder().decode(BrowserSettings.self, from: old)
        XCTAssertTrue(settings.lockPrivateTabs)
        XCTAssertFalse(BrowserSettings().sharePrivateWebsiteData)
        XCTAssertFalse(settings.sharePrivateWebsiteData)
        var exceptions = PrivateSignInExceptions()
        let site = URL(string: "https://example.org/login")
        let persistent = try XCTUnwrap(exceptions.add(for: site))
        XCTAssertEqual(settings.privateStoreID(for: site, exceptions: exceptions), persistent)
        settings.sharePrivateWebsiteData = true
        let saved = try JSONEncoder().encode(settings)
        settings = try JSONDecoder().decode(BrowserSettings.self, from: saved)
        XCTAssertTrue(settings.sharePrivateWebsiteData)
        XCTAssertNil(settings.privateStoreID(for: site, exceptions: exceptions))
        XCTAssertEqual(exceptions.storeID(for: site), persistent)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("example.org"))
    }

    func testPrivateStoreIdentityAndLastPageCleanup() {
        final class Store { var signedIn = false }
        var session = PrivateSession<Store>()
        let isolated = session.store(sharing: false, make: Store.init)
        isolated.signedIn = true
        XCTAssertFalse(session.store(sharing: false, make: Store.init).signedIn)
        XCTAssertNil(session.retire())
        var tabs = TabStore()
        let site = URL(string: "https://example.org/")
        let regular = tabs.open(url: URL(string: "https://regular.example/"), mode: .normal)
        tabs.showPrivateStartPage()
        let first = tabs.open(url: site, mode: .private)
        let second = tabs.open(url: site, mode: .private)
        let shared = session.store(sharing: true, make: Store.init)
        XCTAssertFalse(shared.signedIn)
        shared.signedIn = true
        tabs.close(first.id)
        XCTAssertTrue(tabs.hasPrivatePages)
        XCTAssertTrue(session.store(sharing: true, make: Store.init).signedIn)
        XCTAssertEqual(SessionSnapshot(capturing: tabs).tabs.map(\.id), [regular.id])
        tabs.closePrivateSelection([second.id])
        XCTAssertFalse(tabs.hasPrivatePages)
        XCTAssertFalse(tabs.tabs(in: .private).isEmpty)
        XCTAssertTrue(session.retire() === shared)
        XCTAssertFalse(session.store(sharing: true, make: Store.init).signedIn)
        let final = tabs.open(url: site, mode: .private)
        tabs.close(final.id)
        XCTAssertFalse(tabs.hasPrivatePages)
        tabs.open(url: site, mode: .private)
        tabs.closeAll(in: .private)
        XCTAssertFalse(tabs.hasPrivatePages)
    }
}
