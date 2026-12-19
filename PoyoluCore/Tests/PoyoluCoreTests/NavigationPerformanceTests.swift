import XCTest
@testable import PoyoluCore

final class NavigationPerformanceTests: XCTestCase {
    func testScriptletsPreserveOrderAndAllExceptions() {
        let rules = FilterParser.parse("""
        news.site.test##+js(set, first, true)
        site.test,news.site.test##+js(set, second, false)
        site.test,~login.site.test##+js(set, third, true)
        site.test##+js(set, second, false)
        site.test##+js(aopr, blocked)
        news.site.test#@#+js(set, second, false)
        help.site.test#@#+js()
        """).scriptlets
        XCTAssertEqual(rules.count, 7)
        let global = ScriptletFilter(name: "aopr", args: [], includeDomains: [],
                                     excludeDomains: ["login.site.test"], isException: true)
        let all = rules + [global]
        let index = ScriptletIndex(all)
        for host in ["news.site.test", "WWW.News.Site.Test.", "help.site.test", "site.test",
                     "login.site.test", "notsite.test", "unrelated.example"] {
            XCTAssertEqual(index.invocations(for: host), ScriptletLibrary.invocations(for: host, in: all), host)
        }
        XCTAssertEqual(index.invocations(for: "news.site.test").compactMap { $0.args.first }, ["first", "third"])
        XCTAssertTrue(index.invocations(for: "help.site.test").isEmpty)
        XCTAssertTrue(ScriptletIndex([]).invocations(for: "site.test").isEmpty)
    }

    func testBatchMatchesIndividualDecisionsIncludingPageExceptions() {
        let list = FilterParser.parse("""
        ||ads.test^$third-party
        /banner-ads/*
        @@||ads.test/allowed^$image
        @@||site.test/account^$document
        ||iframe.test^$subdocument
        """)
        let matcher = FilterMatcher(filters: list.effectiveNetwork)
        let items: [(URL, FilterResourceType)] = [
            (URL(string: "https://ads.test/pixel")!, .image),
            (URL(string: "https://ads.test/allowed")!, .image),
            (URL(string: "https://ads.test/allowed")!, .script),
            (URL(string: "https://s.site.test/banner-ads/a")!, .image),
            (URL(string: "https://iframe.test/")!, .document),
            (URL(string: "data:,hi")!, .raw)
        ]
        for path in ["site.test/news", "site.test/account?view=1", "ads.test/", "shop.test/"] {
            let page = URL(string: "https://" + path)!
            let expected = items.filter { matcher.shouldBlock($0.0, pageURL: page, type: $0.1) }.map(\.0)
            XCTAssertEqual(matcher.blockedResources(items, pageURL: page), expected, path)
            if path.contains("account") { XCTAssertTrue(expected.isEmpty) }
            if path.contains("news") { XCTAssertFalse(expected.isEmpty) }
        }
    }
}
