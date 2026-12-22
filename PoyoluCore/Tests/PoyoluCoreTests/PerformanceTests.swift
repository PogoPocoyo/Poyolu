import XCTest
@testable import PoyoluCore

/// Behaviour of the indexed matcher and the early-exit history search.
final class PerformanceTests: XCTestCase {
    func testPendingHistoryEditsKeepDeletionsWhenReplayedAfterLoad() {
        let example = URL(string: "https://example.test/article")!
        let other = URL(string: "https://unrelated.test")!
        let start = Date(timeIntervalSince1970: 1000)
        let cut = start.addingTimeInterval(3)
        let saved = [HistoryEntry(url: example, title: "Old", visitedAt: start),
                     HistoryEntry(url: other, title: "Unrelated", visitedAt: start)]
        var loaded = History(entries: saved)
        let pending: [History.Mutation] = [
            .visit(example, "Before clear", start.addingTimeInterval(1)),
            .clear(nil),
            .visit(other, "After clear", start.addingTimeInterval(2)),
            .visit(example, "After clear", cut),
            .clear(cut),
            .title("Retitled", other),
        ]
        for mutation in pending { loaded.apply(mutation) }
        XCTAssertEqual(loaded.entries.map(\.url), [other])
        XCTAssertEqual(loaded.entries.map(\.title), ["Retitled"])
        loaded.apply(.forgetSite("unrelated.test"))
        XCTAssertTrue(loaded.entries.isEmpty)
    }


    func testGenericFiltersAreFoundThroughTheirTextIndex() {
        let list = FilterParser.parse("""
        /banner-ads/*
        -adserver.
        &ad_slot=
        @@/banner-ads/allowed$image
        """)
        let matcher = FilterMatcher(filters: list.network)
        func blocked(_ url: String, type: FilterResourceType = .image) -> Bool {
            matcher.shouldBlock(URL(string: url)!, pageHost: "news.test", type: type)
        }
        XCTAssertTrue(blocked("https://cdn.test/BANNER-ADS/x.png"), "case-insensitive")
        XCTAssertTrue(blocked("https://img.test/a-adserver.js", type: .script))
        XCTAssertTrue(blocked("https://img.test/p?x=1&ad_slot=4"))
        XCTAssertFalse(blocked("https://cdn.test/banner/x.png"))
        XCTAssertFalse(blocked("https://cdn.test/banner-ads/allowed.png"), "exception")
        XCTAssertTrue(blocked("https://cdn.test/banner-ads/allowed.js", type: .script), "exception is image-only")
    }

    /// Two generic filters whose literal text is exactly four letters and the
    /// same piece used to crash the index build (an empty 1...0 range).
    func testFiltersWithTheSameFourLetterTokenDontCrash() {
        let list = FilterParser.parse("""
        /ads^
        /ads^$script
        -ads-
        """)
        XCTAssertGreaterThanOrEqual(list.network.count, 2)
        let matcher = FilterMatcher(filters: list.network)
        XCTAssertTrue(matcher.shouldBlock(URL(string: "https://x.test/ads/1.png")!, pageHost: "a.test", type: .image))
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://x.test/adsl/1.png")!, pageHost: "a.test", type: .image))
    }

    func testFourLetterPieces() {
        XCTAssertEqual(FilterMatcher.grams(of: "abc"), [])
        XCTAssertEqual(FilterMatcher.grams(of: "abcdab").count, 3)
        XCTAssertEqual(FilterMatcher.grams(of: "aaaaaa").count, 1, "repeated pieces are listed once")
    }

    func testHistorySearchStopsAtLimitAndMatchesFullSearch() {
        let now = Date()
        let entries = (0..<500).map { index in
            HistoryEntry(url: URL(string: "https://site\(index % 7).test/page/\(index)")!,
                         title: index % 3 == 0 ? "Swift news \(index)" : "Other \(index)",
                         visitedAt: now.addingTimeInterval(Double(-index)))
        }
        let history = History(entries: entries)
        for query in ["swift", "site3", "page/1", "nothing-here", ""] {
            XCTAssertEqual(history.search(query, limit: 12), Array(history.search(query).prefix(12)), query)
        }
    }

    func testMergingVisitsMadeWhileHistoryLoaded() {
        let old = Date(timeIntervalSince1970: 1000)
        var history = History(entries: [HistoryEntry(url: URL(string: "https://a.test")!, title: "A", visitedAt: old)])
        history.merge(newer: [
            HistoryEntry(url: URL(string: "https://b.test")!, title: "B", visitedAt: old.addingTimeInterval(20)),
            HistoryEntry(url: URL(string: "https://a.test")!, title: "A", visitedAt: old.addingTimeInterval(10)),
        ])
        XCTAssertEqual(history.entries.map(\.url.host), ["b.test", "a.test"], "the stale duplicate of a.test is dropped")
    }

    func testBulkCloseMatchesSequentialCloseForEverySelection() {
        let ids = (0..<8).map { _ in UUID() }
        for mask in 0..<(1 << ids.count) {
            let head = ids.enumerated().map { index, id in
                TabRecord(id: id, mode: mask & (1 << index) == 0 ? .normal : .private)
            }
            // Also include all-normal and all-private lists while exercising
            // the large-list fast path.
            let tabs = head + (0..<248).map { index in
                TabRecord(mode: head[index % head.count].mode)
            }
            for id in [nil] + ids.map(Optional.some) {
                for mode in BrowsingMode.allCases {
                    var bulk = TabStore(tabs: tabs, selectedID: id)
                    // Include a remembered normal selection when a private
                    // tab is active or another normal tab is selected.
                    if let id, let normal = tabs.first(where: { $0.mode == .normal }) {
                        bulk.select(normal.id)
                        bulk.select(id)
                    }
                    var sequential = bulk
                    for tab in sequential.tabs(in: mode) { sequential.close(tab.id) }
                    bulk.closeAll(in: mode)
                    XCTAssertEqual(bulk, sequential, "mask: \(mask), selection: \(String(describing: id)), mode: \(mode)")
                }
            }
        }
    }

    func testBulkClosePreservesFirstIDSemanticsForDuplicateIDs() {
        let id = UUID()
        let tabs = [TabRecord(id: id, mode: .normal),
                    TabRecord(id: id, mode: .private),
                    TabRecord(mode: .private)] + (0..<253).map { _ in TabRecord(mode: .normal) }
        for mode in BrowsingMode.allCases {
            var bulk = TabStore(tabs: tabs, selectedID: id)
            var sequential = bulk
            for tab in sequential.tabs(in: mode) { sequential.close(tab.id) }
            bulk.closeAll(in: mode)
            XCTAssertEqual(bulk, sequential)
        }
    }

    func testCloseSelectsNearestNeighbourAcrossOtherModes() {
        let first = TabRecord(mode: .normal), middle = TabRecord(mode: .normal)
        let last = TabRecord(mode: .normal), other = TabRecord(mode: .private)
        var tabs = TabStore(tabs: [first, other, middle, last], selectedID: middle.id)
        tabs.close(middle.id)
        XCTAssertEqual(tabs.selectedID, last.id)
        tabs.close(last.id)
        XCTAssertEqual(tabs.selectedID, first.id)
        tabs.close(first.id)
        XCTAssertEqual(tabs.selectedID, other.id)
        tabs.close(other.id)
        XCTAssertNil(tabs.selectedID)
    }
}
