import XCTest
@testable import PoyoluCore

/// Behaviour of the indexed matcher and the early-exit history search.
final class PerformanceTests: XCTestCase {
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
}
