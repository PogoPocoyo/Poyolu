import XCTest
@testable import PoyoluCore

final class OverviewUpdateTests: XCTestCase {
    func testMovingMidpointAndReversal() {
        let anchor = CGPoint(x: 90, y: 480)
        for factor: CGFloat in [0.93, 0.55, 0.2, 0.75, 1] {
            let p = OverviewPinch.Pose(scale: factor, anchor: anchor, midpoint: CGPoint(x: 125, y: 305))
            XCTAssertEqual(p.scale, max(0.35, factor))
            XCTAssertEqual(anchor.x * p.scale + p.offset.width, 125, accuracy: 0.001)
            XCTAssertEqual(anchor.y * p.scale + p.offset.height, 305, accuracy: 0.001)
        }
    }

    func testPinchDirectionReversalAndInterruption() {
        XCTAssertFalse(OverviewPinch.accepts(scale: 0.9, velocity: -2, zoom: 2, minimum: 1))
        XCTAssertFalse(OverviewPinch.accepts(scale: 1.02, velocity: 1, zoom: 1, minimum: 1))
        XCTAssertTrue(OverviewPinch.accepts(scale: 0.99, velocity: -1, zoom: 1, minimum: 1))
        let travel = [1, 0.74, 0.1, 0.74, 1.2].map { OverviewPinch.progress(scale: CGFloat($0)) }
        XCTAssertEqual(travel, [0, 0.5, 1, 0.5, 0])
        XCTAssertFalse(OverviewPinch.commit(scale: 0.2, cancelled: true))
        XCTAssertFalse(OverviewPinch.commit(scale: 0.98, cancelled: false))
        XCTAssertTrue(OverviewPinch.commit(scale: 0.7, cancelled: false))
    }

    func testEachCardHasOneOwnerAndOnlyAnArmedDropCloses() {
        let ids = (0..<32).map { _ in UUID() }
        let available = Set(ids)
        let source = UUID()
        var hold = TabLiftSelection(anchor: ids[0], source: source)
        for id in ids.reversed() {
            hold.tapCard(id, eligible: available)
            let grid = available.subtracting(hold.ids)
            XCTAssertTrue(grid.isDisjoint(with: hold.ids))
            XCTAssertEqual(grid.count + hold.pickups.count + 1, ids.count)
            XCTAssertEqual(Set(hold.pickups + [hold.anchor]), hold.ids)
        }
        XCTAssertEqual(hold.pickups.prefix(2).map { $0 }, [ids[1], ids[2]])
        XCTAssertEqual(hold.closeIDs(previous: .armed, released: .armed, eligible: available), available)
        XCTAssertNil(hold.closeIDs(previous: .armed, released: .hidden, eligible: available))
        XCTAssertNil(hold.closeIDs(previous: .armed, released: .armed, eligible: available.subtracting([ids[3]])))
        hold.tapCard(ids[1], eligible: available)
        XCTAssertFalse(hold.pickups.contains(ids[1]))
        hold.tapSpace(UUID())
        XCTAssertNil(hold.closeIDs(previous: .armed, released: .armed, eligible: available))
        hold.tapSpace(source)
        XCTAssertNil(hold.closeIDs(previous: .armed, released: .armed, eligible: available))
    }

    func testPrivateStackStaysPrivateOnRelease() {
        let first = UUID(), second = UUID(), space = UUID()
        let eligible: Set<UUID> = [first, second]
        var hold = TabLiftSelection(anchor: first, source: nil)
        hold.tapCard(second, eligible: eligible)
        hold.tapSpace(space)
        XCTAssertNil(hold.destination)
        XCTAssertNil(hold.dropTarget(hover: space, insideGrid: true, spaces: [space], eligible: eligible))
        XCTAssertEqual(hold.closeIDs(previous: .armed, released: .armed, eligible: eligible), eligible)
    }

    func testBinRequiresDownwardTravelAndEntryBeforeRelease() {
        let hold = TabLiftSelection(anchor: UUID(), source: UUID())
        let bar = CGRect(x: 0, y: 800, width: 430, height: 82)
        func zone(_ x: CGFloat, _ y: CGFloat, from start: CGFloat = 430) -> TabLiftSelection.Bin {
            hold.bin(at: CGPoint(x: x, y: y), start: CGPoint(x: x, y: start), bar: bar)
        }
        XCTAssertEqual(zone(215, 739), .hidden)
        XCTAssertEqual(zone(215, 799), .preview)
        XCTAssertEqual(zone(215, 800), .armed)
        XCTAssertEqual(zone(215, 881), .armed)
        XCTAssertEqual(zone(215, 882), .hidden)
        XCTAssertEqual(zone(-1, 830), .hidden)
        XCTAssertEqual(zone(215, 805, from: 790), .hidden)
        XCTAssertNil(hold.closeIDs(previous: .preview, released: .armed, eligible: hold.ids))
        XCTAssertNil(hold.closeIDs(previous: .armed, released: .preview, eligible: hold.ids))
        XCTAssertNil(hold.dropTarget(hover: nil, insideGrid: true, spaces: [], eligible: hold.ids))
    }

    func testAccentRoundTripAndLegibility() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for value in [0, 0xffffff, 0x15aabb, 0xff0000, 0x01010f] {
            let exact = BrowserAccent(value)
            defaults.set(exact.rgb, forKey: BrowserAccent.key)
            let saved = BrowserAccent(try XCTUnwrap(UserDefaults(suiteName: suite)?.integer(forKey: BrowserAccent.key)))
            XCTAssertEqual(exact, saved)
            XCTAssertEqual(BrowserAccent(red: saved.channels[0], green: saved.channels[1], blue: saved.channels[2]), exact)
            XCTAssertGreaterThanOrEqual(BrowserAccent.luminance(saved.readable(dark: true, highContrast: true)), 0.58)
            XCTAssertLessThanOrEqual(BrowserAccent.luminance(saved.readable(dark: false, highContrast: true)), 0.10)
        }
        XCTAssertEqual(BrowserAccent(0x1000000).rgb, BrowserAccent.system)
        XCTAssertEqual(BrowserAccent(-4).rgb, BrowserAccent.system)
    }

    @available(macOS 14, *)
    func testRenameAndSwitchCannotMoveHeldStackAcrossProfiles() async throws {
        try await MainActor.run {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let spaces = ProfileSpaces(defaults: defaults)
            var tabs = TabStore(), profiles = SignInProfiles()
            let work = try XCTUnwrap(profiles.add("Research"))
            let site = URL(string: "https://fixture.test/")!
            let a = tabs.open(url: site, mode: .normal)
            let b = tabs.open(url: site, mode: .normal, profileID: work)
            spaces.reconcile(tabs, profiles: profiles)
            let source = spaces.currentID
            profiles.setAutoClear("fixture.test", enabled: true, in: work)
            profiles.rename(work, to: "Labs")
            profiles.prefer(work)
            spaces.reconcile(tabs, profiles: profiles)
            spaces.resolveSelection(&tabs)
            XCTAssertEqual(tabs.selectedID, b.id)
            XCTAssertEqual(spaces.visibleTabs(in: tabs), [b])
            XCTAssertNil(spaces.transfer([a.id], from: source, to: spaces.currentID))
            XCTAssertEqual(spaces.assignment[a.id], source)
            XCTAssertEqual(profiles.all.last?.autoClear, ["fixture.test"])
            XCTAssertTrue(profiles.all[0].autoClear.isEmpty)
            profiles.prefer(nil)
            spaces.reconcile(tabs, profiles: profiles)
            spaces.resolveSelection(&tabs)
            XCTAssertEqual(tabs.selectedID, a.id)
            XCTAssertEqual(tabs.tabs.count, 2)
        }
    }
}
