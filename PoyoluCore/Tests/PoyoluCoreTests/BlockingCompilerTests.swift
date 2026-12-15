import Foundation
import XCTest
@testable import PoyoluCore

final class BlockingCompilerTests: XCTestCase {
    func testNativeRuleFieldsAndCorrectScopeForFrameAndCase() throws {
        let rules = try compile("""
        ||example.test/Ads|$subdocument,match-case
        """).flatMap(decode)
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules[0].trigger["load-context"] as? [String], ["child-frame"])
        XCTAssertEqual(rules[0].trigger["resource-type"] as? [String], ["document"])
        XCTAssertEqual(rules[0].trigger["url-filter-is-case-sensitive"] as? Bool, true)
        XCTAssertTrue(try enabled(rules[0].trigger, request: "https://example.test/Ads", page: "https://page.test/"))
        XCTAssertFalse(try enabled(rules[0].trigger, request: "https://example.test/ads", page: "https://page.test/"))
    }

    func testPathSpecificDocumentAndHideExceptions() throws {
        let batches = try compile("""
        ||ads.test/ad.js|
        ##.generic
        site.test##.specific
        @@||site.test/photos^$document
        @@||site.test/search^$generichide
        @@||site.test/checkout^$elemhide
        @@||site.test/support^$specifichide
        @@||ads.test/ad.js|
        """).map(decode)
        let network = try XCTUnwrap(batches.first { $0.first?.type == "block" })
        let generic = try XCTUnwrap(batches.first { $0.first?.selector?.contains(".generic") == true })
        let specific = try XCTUnwrap(batches.first { $0.first?.selector?.contains(".specific") == true })
        let ad = "https://ads.test/ad.js"
        for rules in [network, generic, specific] {
            XCTAssertFalse(try applies(rules, request: ad, page: "https://site.test/photos"))
        }
        XCTAssertTrue(try applies(generic, request: ad, page: "https://site.test/photoshop"))
        XCTAssertTrue(try applies(specific, request: ad, page: "https://site.test/photoshoot"))
        XCTAssertFalse(try applies(generic, request: ad, page: "https://site.test/search?q=flower"))
        XCTAssertTrue(try applies(specific, request: ad, page: "https://site.test/search?q=flower"))
        XCTAssertTrue(try applies(generic, request: ad, page: "https://site.test/support"))
        XCTAssertFalse(try applies(specific, request: ad, page: "https://site.test/support"))
        XCTAssertFalse(try applies(generic, request: ad, page: "https://site.test/checkout"))
        XCTAssertFalse(try applies(specific, request: ad, page: "https://site.test/checkout"))
        XCTAssertFalse(try applies(network, request: ad, page: "https://site.test/related"))
        XCTAssertTrue(try applies(generic, request: ad, page: "https://site.test/related"))
    }

    func testImportantBlockStillHonorsUserAndDocumentAllowlist() throws {
        let batches = try compile("""
        ||ads.test/ad.js|$important
        @@||ads.test/ad.js|
        @@||site.test/account|$document
        """, disabledSites: ["user.test"]).map(decode)
        let important = try XCTUnwrap(batches.first)
        let request = "https://ads.test/ad.js"
        XCTAssertTrue(try applies(important, request: request, page: "https://site.test/start"))
        XCTAssertFalse(try applies(important, request: request, page: "https://site.test/account"))
        XCTAssertFalse(try applies(important, request: request, page: "https://www.user.test/start"))
        XCTAssertTrue(try applies(important, request: request, page: "https://notuser.test/start"))
        XCTAssertTrue(try applies(important, request: request, page: "https://user.test@example.test/start"))
    }

    func testMixedTopSiteConditionsAndNestedSelectorException() throws {
        let batches = try compile("""
        ||ads.test/normal.js|$domain=site.test|~login.site.test
        ||ads.test/always.js|
        site.test##.sidebar
        login.site.test#@#.sidebar
        """).map(decode)
        let network = try XCTUnwrap(batches.first)
        let unconditional = batches[1]
        let cosmetic = batches[2]
        XCTAssertTrue(try applies(network, request: "https://ads.test/normal.js", page: "https://x.site.test/"))
        XCTAssertFalse(try applies(network, request: "https://ads.test/normal.js", page: "https://x.login.site.test/"))
        XCTAssertFalse(try applies(network, request: "https://ads.test/normal.js", page: "https://notsite.test/"))
        XCTAssertFalse(try applies(network, request: "https://ads.test/normal.js", page: "https://evil.test/https://site.test/"))
        XCTAssertTrue(try applies(unconditional, request: "https://ads.test/always.js", page: "https://login.site.test/"))
        XCTAssertTrue(try applies(cosmetic, request: "https://news.site.test/", page: "https://news.site.test/"))
        XCTAssertFalse(try applies(cosmetic, request: "https://login.site.test/", page: "https://login.site.test/"))
    }

    func testBadfilterCancelsNativeRuleAcrossLists() throws {
        var list = FilterParser.parse("""
        ||sample.test/removed.js|$script
        ||sample.test/kept.js|$script
        """)
        list.append(FilterParser.parse("||sample.test/removed.js|$badfilter,script"))
        let rules = try ContentRuleCompiler.compile(list).chunks.flatMap(decode)
        XCTAssertEqual(rules.map(\.type), ["block"])
        XCTAssertTrue(try applies(rules, request: "https://sample.test/kept.js", page: "https://page.test/"))
        XCTAssertFalse(try applies(rules, request: "https://sample.test/removed.js", page: "https://page.test/"))
    }

    func testBisectionAlwaysRepeatsEveryExceptionAndStopsAfterOneBodyRule() throws {
        let output = ContentRuleCompiler.compile(FilterParser.parse("""
        ||ads.test/one.js|
        ||ads.test/two.js|
        ||ads.test/three.js|
        @@||ads.test/three.js|
        @@||site.test/photos^$document
        """), disabledSites: ["other.test"])
        let original = try XCTUnwrap(output.batches.first)
        XCTAssertEqual(original.bodyCount, 3)
        let originalRules = try decode(original.json)
        let splits = original.split()
        XCTAssertEqual(splits.map(\.bodyCount), [1, 2])
        XCTAssertTrue(splits[0].split().isEmpty)
        for child in splits + splits[1].split() {
            let childRules = try decode(child.json)
            XCTAssertEqual(childRules.count - child.bodyCount, originalRules.count - original.bodyCount)
            let originalTail = originalRules.dropFirst(original.bodyCount).map { $0.trigger as NSDictionary }
            let childTail = childRules.dropFirst(child.bodyCount).map { $0.trigger as NSDictionary }
            XCTAssertEqual(originalTail, childTail)
        }
    }

    private struct Rule {
        var trigger: [String: Any]
        var type: String
        var selector: String?
    }

    private func compile(_ text: String, disabledSites: [String] = []) -> [String] {
        ContentRuleCompiler.compile(FilterParser.parse(text), disabledSites: disabledSites).chunks
    }

    private func decode(_ json: String) throws -> [Rule] {
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]])
        return try rows.map { row in
            let action = try XCTUnwrap(row["action"] as? [String: String])
            return Rule(trigger: try XCTUnwrap(row["trigger"] as? [String: Any]),
                        type: try XCTUnwrap(action["type"]), selector: action["selector"])
        }
    }

    /// Model WebKit ordering for URL conditions. This checks emitted scope and precedence;
    /// it does not claim to test platform compilation or all WebKit trigger fields.
    private func applies(_ rules: [Rule], request: String, page: String) throws -> Bool {
        var applied = false
        for rule in rules where try enabled(rule.trigger, request: request, page: page) {
            applied = rule.type != "ignore-previous-rules"
        }
        return applied
    }

    private func enabled(_ trigger: [String: Any], request: String, page: String) throws -> Bool {
        func matches(_ regex: String, _ url: String, caseSensitive: Bool) throws -> Bool {
            let expr = try NSRegularExpression(pattern: regex, options: caseSensitive ? [] : [.caseInsensitive])
            return expr.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
        }
        let pattern = try XCTUnwrap(trigger["url-filter"] as? String)
        let caseSensitive = trigger["url-filter-is-case-sensitive"] as? Bool ?? false
        if try !matches(pattern, request, caseSensitive: caseSensitive) { return false }
        let pageCaseSensitive = trigger["top-url-filter-is-case-sensitive"] as? Bool ?? false
        if let patterns = trigger["if-top-url"] as? [String],
           try !patterns.contains(where: { try matches($0, page, caseSensitive: pageCaseSensitive) }) { return false }
        if let patterns = trigger["unless-top-url"] as? [String],
           try patterns.contains(where: { try matches($0, page, caseSensitive: pageCaseSensitive) }) { return false }
        return true
    }
}
