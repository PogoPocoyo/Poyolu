import XCTest
@testable import PoyoluCore

final class TabArrangementTests: XCTestCase {
    private func tab(_ host: String, _ title: String) -> TabRecord {
        TabRecord(url: URL(string: "https://\(host)/page"), title: title, mode: .normal)
    }

    func testArrangementMatchesDirectComparisonAcrossAllModes() {
        let sample = [tab("B.example", " Page 10 "), tab("a.example", "Page 2"),
                      TabRecord(mode: .private), tab("b.example", "Page 2"),
                      tab("a.example", ""), tab("b.example", " Page 2 ")]
        for tabs in [[], sample, Array(sample.reversed())] {
            for sort in OpenTabSort.allCases {
                func host(_ tab: TabRecord) -> String { tab.url?.host?.lowercased() ?? "Other pages" }
                let expected = tabs.enumerated().sorted { a, b in
                    if sort == .website {
                        let result = host(a.element).localizedStandardCompare(host(b.element))
                        if result != .orderedSame { return result == .orderedAscending }
                    }
                    if sort != .manual {
                        let result = a.element.displayTitle.localizedStandardCompare(b.element.displayTitle)
                        if result != .orderedSame { return result == .orderedAscending }
                    }
                    return a.offset < b.offset
                }.map(\.element)
                let flat = TabArrangement.arrange(tabs, sort: sort, groupByHost: false)
                XCTAssertEqual(flat.map(\.tabs), [expected])
                let groups = TabArrangement.arrange(tabs, sort: sort, groupByHost: true)
                var seen = Set<String>()
                XCTAssertEqual(groups.map(\.id), expected.map(host).filter { seen.insert($0).inserted })
                for group in groups {
                    XCTAssertEqual(group.tabs, expected.filter { host($0) == group.id })
                }
            }
        }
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
