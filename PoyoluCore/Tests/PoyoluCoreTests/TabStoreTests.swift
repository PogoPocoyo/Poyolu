import XCTest
@testable import PoyoluCore

final class TabStoreTests: XCTestCase {
    let a = URL(string: "https://a.example")!
    let b = URL(string: "https://b.example")!
    let c = URL(string: "https://c.example")!

    func testOpenSelectAndUpdate() {
        var store = TabStore()
        let first = store.open(url: a, mode: .normal)
        let second = store.open(url: b, mode: .normal)
        XCTAssertEqual(store.selectedID, second.id)
        store.select(first.id)
        XCTAssertEqual(store.selected?.url, a)
        store.update(first.id, url: c, title: "C")
        XCTAssertEqual(store.tab(first.id)?.url, c)
        XCTAssertEqual(store.tab(first.id)?.displayTitle, "C")
    }

    func testMoveBeforeAnotherTabAndToEnd() {
        var store = TabStore()
        let first = store.open(url: a, mode: .normal)
        let second = store.open(url: b, mode: .normal)
        let third = store.open(url: c, mode: .normal)
        store.move(third.id, before: first.id)
        XCTAssertEqual(store.tabs.map(\.id), [third.id, first.id, second.id])
        store.move(third.id, before: nil)
        XCTAssertEqual(store.tabs.map(\.id), [first.id, second.id, third.id])
        store.move(first.id, before: first.id)
        XCTAssertEqual(store.tabs.map(\.id), [first.id, second.id, third.id])
    }

    func testLinksInheritModeAndOpenNextToSource() {
        var store = TabStore()
        let normal = store.open(url: a, mode: .normal)
        let last = store.open(url: b, mode: .normal)
        let priv = store.open(url: c, mode: .private)

        let fromNormal = store.openLink(b, from: normal.id)!
        XCTAssertEqual(fromNormal.mode, .normal)
        XCTAssertEqual(store.tabs.map(\.id), [normal.id, fromNormal.id, last.id, priv.id])

        let fromPrivate = store.openLink(a, from: priv.id)!
        XCTAssertEqual(fromPrivate.mode, .private)
        XCTAssertEqual(store.tabs(in: .private).count, 2)

        XCTAssertNil(store.openLink(a, from: UUID()))
    }

    func testClosingSelectsNeighbourInSameMode() {
        var store = TabStore()
        let t1 = store.open(url: a, mode: .normal)
        let p1 = store.open(url: a, mode: .private)
        let t2 = store.open(url: b, mode: .normal)
        let t3 = store.open(url: c, mode: .normal)

        store.select(t2.id)
        store.close(t2.id)
        XCTAssertEqual(store.selectedID, t3.id, "the tab that slid into place is selected")
        store.close(t3.id)
        XCTAssertEqual(store.selectedID, t1.id, "falls back to the previous normal tab")
        store.close(t1.id)
        XCTAssertEqual(store.selectedID, p1.id, "falls back to the other mode when none are left")
        store.close(p1.id)
        XCTAssertNil(store.selectedID)
        XCTAssertTrue(store.tabs.isEmpty)
    }

    func testClosingUnselectedTabKeepsSelection() {
        var store = TabStore()
        let t1 = store.open(url: a, mode: .normal)
        let t2 = store.open(url: b, mode: .normal)
        store.close(t1.id)
        XCTAssertEqual(store.selectedID, t2.id)
    }

    func testCloseAllPrivate() {
        var store = TabStore()
        let n = store.open(url: a, mode: .normal)
        store.open(url: b, mode: .private)
        store.open(url: c, mode: .private)
        store.closeAll(in: .private)
        XCTAssertEqual(store.tabs.map(\.id), [n.id])
        XCTAssertEqual(store.selectedID, n.id)
    }

    func testPrivateGridLastWebsiteCloseReturnsToIncognitoEvenWithNormalSelection() {
        var store = TabStore()
        let normal = store.open(url: a, mode: .normal)
        let privatePage = store.open(url: b, mode: .private, select: false)
        store.close(privatePage.id)
        store.showPrivateStartPage()
        XCTAssertEqual(store.selected?.mode, .private)
        XCTAssertNil(store.selected?.url)
        XCTAssertEqual(store.lastNormalSelectedID, normal.id)
        XCTAssertEqual(store.tabs(in: .normal), [normal])
    }

    func testPrivateGridCloseAllCreatesOneBlankWithoutTouchingNormalTabs() {
        var store = TabStore()
        let normal = store.open(url: a, mode: .normal)
        store.open(url: b, mode: .private)
        store.open(url: c, mode: .private)
        store.closeAll(in: .private)
        store.showPrivateStartPage()
        let blank = store.selected
        store.showPrivateStartPage()
        XCTAssertEqual(store.selected, blank)
        XCTAssertEqual(store.tabs(in: .private).count, 1)
        XCTAssertEqual(blank?.mode, .private)
        XCTAssertNil(blank?.url)
        XCTAssertEqual(store.tabs(in: .normal), [normal])
    }

    func testPrivateStartReusesAnExistingBlank() {
        var store = TabStore()
        let blank = store.open(mode: .private)
        store.open(url: a, mode: .normal)
        let page = store.open(url: b, mode: .private, select: false)
        store.showPrivateStartPage()
        XCTAssertEqual(store.selectedID, blank.id)
        XCTAssertEqual(store.tabs(in: .private), [blank, page])
    }

    func testLastNormalSelectionIsTrackedWhilePrivateIsSelected() {
        var store = TabStore()
        let n1 = store.open(url: a, mode: .normal)
        store.open(url: b, mode: .normal)
        store.select(n1.id)
        store.open(url: c, mode: .private)
        XCTAssertEqual(store.selected?.mode, .private)
        XCTAssertEqual(store.lastNormalSelectedID, n1.id)
    }

    func testDisplayTitleFallbacks() {
        XCTAssertEqual(TabRecord(mode: .normal).displayTitle, "Essentials")
        XCTAssertEqual(TabRecord(url: URL(string: "https://www.site.example/x")!, title: "  ", mode: .normal).displayTitle, "site.example")
    }
}

final class EssentialsTests: XCTestCase {
    func testPinRenameReorderRemove() throws {
        var essentials = Essentials()
        let one = try essentials.add(url: URL(string: "https://one.example")!, title: "One")
        let two = try essentials.add(url: URL(string: "https://two.example")!, title: "")
        let three = try essentials.add(url: URL(string: "https://three.example")!, title: "Three")
        XCTAssertEqual(two.title, "two.example", "empty titles fall back to the site")

        essentials.rename(one.id, to: "  First  ")
        XCTAssertEqual(essentials.pins[0].title, "First")
        essentials.rename(one.id, to: "")
        XCTAssertEqual(essentials.pins[0].title, "one.example")

        // Drag "three" to the front.
        essentials.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(essentials.pins.map(\.id), [three.id, one.id, two.id])
        // Drag the first to the end.
        essentials.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(essentials.pins.map(\.id), [one.id, two.id, three.id])
        // Move several at once.
        essentials.move(fromOffsets: IndexSet([0, 2]), toOffset: 2)
        XCTAssertEqual(essentials.pins.map(\.id), [two.id, one.id, three.id])

        essentials.shift(three.id, by: -1)
        XCTAssertEqual(essentials.pins.map(\.id), [two.id, three.id, one.id])
        essentials.shift(two.id, by: -1)
        XCTAssertEqual(essentials.pins.map(\.id), [two.id, three.id, one.id], "can't move past the start")

        essentials.remove(two.id)
        XCTAssertEqual(essentials.pins.map(\.id), [three.id, one.id])
    }

    func testPinningIsDeduplicatedAndWebOnly() throws {
        var essentials = Essentials()
        let pin = try essentials.add(url: URL(string: "https://Example.com/")!, title: "Example")
        let again = try essentials.add(url: URL(string: "https://example.com#top")!, title: "Other")
        XCTAssertEqual(pin.id, again.id)
        XCTAssertEqual(essentials.pins.count, 1)
        XCTAssertTrue(essentials.isPinned(URL(string: "https://example.com")))
        XCTAssertFalse(essentials.isPinned(URL(string: "https://example.com/other")))

        XCTAssertThrowsError(try essentials.add(url: URL(string: "about:blank")!, title: "x"))
        XCTAssertThrowsError(try essentials.add(url: URL(string: "file:///etc/hosts")!, title: "x"))
    }

    func testLongTitlesAreTrimmed() throws {
        var essentials = Essentials()
        let pin = try essentials.add(url: URL(string: "https://long.example")!, title: String(repeating: "x", count: 500))
        XCTAssertEqual(pin.title.count, Essentials.maxTitleLength)
    }
}
