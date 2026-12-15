import XCTest
@testable import PoyoluCore

final class TabArrangementTests: XCTestCase {
    private func tab(_ host: String, _ title: String) -> TabRecord {
        TabRecord(url: URL(string: "https://\(host)/page"), title: title, mode: .normal)
    }

    func testManualOrderAndUntouchedInput() {
        let tabs = [tab("z.example", "Zeta"), tab("a.example", "Alpha")]
        let groups = TabArrangement.arrange(tabs, sort: .manual, groupByHost: false)
        XCTAssertNil(groups.first?.host)
        XCTAssertEqual(groups.first?.tabs, tabs)
        XCTAssertEqual(TabArrangement.arrange(tabs, sort: .title, groupByHost: false).first?.tabs, Array(tabs.reversed()))
        XCTAssertEqual(tabs.map(\.title), ["Zeta", "Alpha"])
    }

    func testWebsiteGroupingUsesExactHostAndKeepsOrderWithinEachGroup() {
        let first = tab("A.EXAMPLE", "ZZZ")
        let second = tab("sub.a.example", "Aaa")
        let third = tab("a.example", "AAA")
        let groups = TabArrangement.arrange([first, second, third], sort: .manual, groupByHost: true)
        XCTAssertEqual(groups.map(\.host), ["a.example", "sub.a.example"])
        XCTAssertEqual(groups.map(\.tabs), [[first, third], [second]])
    }

    func testWebsiteSortUsesTitleAsSecondaryAndPreservesExactTies() {
        let one = tab("b.example", "Same")
        let two = tab("b.example", "Same")
        let alpha = tab("a.example", "Zeta")
        let early = tab("b.example", "Alpha")
        let arranged = TabArrangement.arrange([one, two, alpha, early], sort: .website, groupByHost: false)
        XCTAssertEqual(arranged.first?.tabs, [alpha, early, one, two])
    }

    func testNoDuplicateIDsOrGroupsWhenArrangingTabs() {
        let tabs = [tab("b.example", "one"), tab("a.example", "two"), tab("b.example", "three")]
        for sort in OpenTabSort.allCases {
            let groups = TabArrangement.arrange(tabs, sort: sort, groupByHost: true)
            XCTAssertEqual(Set(groups.map(\.id)).count, 2)
            XCTAssertEqual(Set(groups.flatMap(\.tabs).map(\.id)), Set(tabs.map(\.id)))
        }
    }
}
