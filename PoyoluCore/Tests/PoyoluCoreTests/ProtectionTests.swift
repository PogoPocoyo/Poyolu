import Foundation
import XCTest
@testable import PoyoluCore

final class ProtectionTests: XCTestCase {
    func testDefaultsAndMigration() throws {
        XCTAssertEqual(BrowserSettings().protectionMode, .advanced)
        let old = try JSONSerialization.data(withJSONObject: ["enabledFilterLists": FilterListCatalog.legacyIDs, "contentBlocking": false])
        var settings = try JSONDecoder().decode(BrowserSettings.self, from: old)
        XCTAssertFalse(settings.contentBlocking)
        XCTAssertTrue(settings.enabledFilterLists.contains("ag-mobile"))
        let manual = try JSONDecoder().decode(BrowserSettings.self, from: Data(#"{"enabledFilterLists":["easyprivacy"]}"#.utf8))
        XCTAssertEqual(manual.protectionMode, .custom)
        XCTAssertEqual(manual.enabledFilterLists, ["easyprivacy"])
        settings.selectProtection(.standard)
        XCTAssertFalse(settings.pageFiltering)
        XCTAssertTrue(settings.enabledFilterLists.contains("ubo-badware"))
        settings.selectProtection(.aggressive)
        XCTAssertTrue(settings.pageFiltering)
        XCTAssertLessThan(settings.enabledFilterLists.count, FilterListCatalog.all.count)
        XCTAssertTrue(settings.enabledFilterLists.contains("ag-social"))
        XCTAssertFalse(settings.enabledFilterLists.contains("peter-lowe"))
        settings.selectProtection(.custom)
        XCTAssertEqual(try JSONDecoder().decode(BrowserSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testExtendedScopeAndExceptions() {
        let list = FilterParser.parse("""
        news.test#?#.badge:contains(Sponsored):upward(1)
        shop.news.test#@?#.badge:contains(Sponsored):upward(1)
        news.test#%#//scriptlet('set-constant', 'adFlag', 'false')
        shop.news.test#@%#//scriptlet('set-constant', 'adFlag', 'false')
        news.test#%#alert(1)
        news.test#%#//scriptlet('arbitrary', 'code')
        news.test##.x:has-text(/regular/)
        news.test#?#.sponsor:has(img)
        """)
        let index = ScriptletIndex(list.scriptlets)
        XCTAssertEqual(list.unsupported, 3)
        XCTAssertEqual(list.cosmetic.count, 1)
        XCTAssertEqual(index.invocations(for: "news.test").map(\.name), ["poyolu-text", "set-constant"])
        XCTAssertTrue(index.invocations(for: "shop.news.test").isEmpty)
        XCTAssertTrue(index.invocations(for: "badnews.test").isEmpty)
    }

    func testSubscriptionsAndPatchOrigin() {
        XCTAssertNil(FilterSubscription("http://unsafe.test/list"))
        XCTAssertNil(FilterSubscription("https://name:password@unsafe.test/list"))
        XCTAssertNotNil(FilterSubscription("https://example.org/list.txt"))
        let base = URL(string: "https://example.org/filters/base.txt")!
        XCTAssertEqual(FilterPatch.location(header: "! Diff-Path: patches/1.patch#base\n", base: base)?.absoluteString,
                       "https://example.org/filters/patches/1.patch#base")
        XCTAssertNil(FilterPatch.location(header: "! Diff-Path: //other.org/update", base: base))
        #if canImport(CryptoKit)
        let patch = Data("diff name:test lines:3 checksum:a34fca364e00\nd2 1\na2 1\nnew\n".utf8)
        XCTAssertEqual(FilterPatch.apply(patch, name: "test", to: Data("line1\nold\nline3\n".utf8)),
                       Data("line1\nnew\nline3\n".utf8))
        XCTAssertNil(FilterPatch.apply(patch, name: "test", to: Data("wrong\nold\nline3\n".utf8)))
        XCTAssertNil(FilterPatch.apply(patch, name: "missing", to: Data()))
        #endif
    }

    func testVideoAndPopupScopes() {
        let list = FilterParser.parse(ProtectionRules.supplemental)
        XCTAssertEqual(list.unsupported, 0)
        let index = ScriptletIndex(list.scriptlets)
        XCTAssertEqual(index.invocations(for: "m.youtube.com").first?.name, "poyolu-video")
        XCTAssertTrue(index.invocations(for: "notyoutube.com").isEmpty)
        let rules = FilterMatcher(filters: list.effectiveNetwork)
        let page = URL(string: "https://news.test/")!
        let ad = URL(string: "https://popads.net/a")!
        XCTAssertTrue(rules.shouldBlock(ad, pageURL: page, type: .popup))
        XCTAssertFalse(rules.shouldBlock(ad, pageURL: page, type: .image))
        let signed = URL(string: "https://cdn.test/?utm_source=test&sig=abc")!
        XCTAssertEqual(LinkCleaner.clean(signed), signed)
        XCTAssertEqual(LinkCleaner.clean(URL(string: "https://news.test/?gad_source=x&id=a%2Fb")!).absoluteString,
                       "https://news.test/?id=a%2Fb")
    }
}
