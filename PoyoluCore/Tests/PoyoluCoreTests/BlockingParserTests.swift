import Foundation
import XCTest
@testable import PoyoluCore

final class BlockingParserTests: XCTestCase {
    private let resource = URL(string: "https://ads.example.test/PIXEL")!
    private let page = URL(string: "https://www.example.test/reading")!

    func testBadfilterCancelsAcrossListsWithoutDisablingDifferentTypes() {
        let ads = FilterParser.parse("""
        ||ads.example.test^$script,domain=example.test
        ||ads.example.test^$image,domain=example.test
        ||ads.example.test^$image,domain=example.test
        """)
        let cancels = FilterParser.parse("""
        ||ads.example.test^$DOMAIN=example.test,badfilter,SCRIPT
        """)
        var combined = ads
        combined.append(cancels)
        XCTAssertEqual(combined.effectiveNetwork.count, 1)
        let matcher = FilterMatcher(filters: combined.effectiveNetwork)
        XCTAssertFalse(matcher.shouldBlock(resource, pageURL: page, type: .script))
        XCTAssertTrue(matcher.shouldBlock(resource, pageURL: page, type: .image))
        XCTAssertFalse(ContentRuleCompiler.compile(combined).chunks.contains { $0.contains(#""resource-type":["script"]"#) })
    }

    func testKnownAndUnknownPreprocessorConditionsCannotLeakOtherBranches() {
        let combined = FilterParser.parse("""
        !#if (env_mobile && !env_firefox)
        ||works.example.test^
        !#if unknown_token
        ||unknown-first.example.test^
        !#else
        ||unknown-else.example.test^
        !#endif
        !#else
        ||desktop-only.example.test^
        !#endif
        ||after.example.test^
        """)
        XCTAssertEqual(combined.effectiveNetwork.map(\.anchorHost), ["works.example.test", "after.example.test"])
    }

    func testDocumentExceptionsApplyToExactPathsAndOnlyWholeLabels() {
        let list = FilterParser.parse("""
        ||ads.example.test^
        @@||news.test/article^$document
        @@*$document,domain=example.org
        @@||account.test^$elemhide
        """)
        let matcher = FilterMatcher(filters: list.effectiveNetwork)
        XCTAssertTrue(matcher.allowsPage(URL(string: "https://news.test/article")!))
        XCTAssertTrue(matcher.allowsPage(URL(string: "https://news.test/article?q=1")!))
        XCTAssertFalse(matcher.allowsPage(URL(string: "https://news.test/articles")!))
        XCTAssertFalse(matcher.allowsPage(URL(string: "https://notnews.test/article")!))
        XCTAssertTrue(matcher.allowsPage(URL(string: "https://m.example.org")!))
        XCTAssertFalse(matcher.allowsPage(URL(string: "https://notexample.org")!))
        XCTAssertTrue(matcher.shouldBlock(resource, pageURL: URL(string: "https://account.test")!, type: .script))
    }

    func testCaseAndPartyScopeAndImportantPriority() {
        let list = FilterParser.parse("""
        ||ads.example.test/PIXEL^$image,match-case,important,domain=example.test|~checkout.example.test
        @@||ads.example.test/PIXEL^$image
        @@||www.example.test/read^$document
        """)
        let matcher = FilterMatcher(filters: list.effectiveNetwork)
        XCTAssertTrue(matcher.shouldBlock(resource, pageURL: page, type: .image))
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://ads.example.test/pixel")!, pageURL: page, type: .image))
        XCTAssertFalse(matcher.shouldBlock(resource, pageURL: URL(string: "https://checkout.example.test")!, type: .image))
        XCTAssertFalse(matcher.shouldBlock(resource, pageURL: URL(string: "https://notexample.test")!, type: .image))
        XCTAssertFalse(matcher.shouldBlock(resource, pageURL: URL(string: "https://www.example.test/read")!, type: .image))
        XCTAssertFalse(matcher.shouldBlock(resource, pageURL: page, type: .script))
    }

    func testTypedFrameRulesAndGuardUnsupportedOptions() {
        let list = FilterParser.parse("""
        ||ads.example.test^$subdocument
        ||tracking.example.test^$redirect=https://unrelated.test/asset
        ||images.example.test^$domain=
        ||media.example.test^$1p,3p
        ||object.example.test^$object
        @@|https://account.test/reset|$document,domain=another.test
        """)
        XCTAssertEqual(list.unsupported, 5)
        let matcher = FilterMatcher(filters: list.effectiveNetwork)
        XCTAssertTrue(matcher.shouldBlock(resource, pageURL: page, type: .document, frame: .childFrame))
        XCTAssertFalse(matcher.shouldBlock(resource, pageURL: page, type: .document, frame: .topFrame))
        XCTAssertFalse(matcher.shouldBlock(resource, pageURL: page, type: .image))
    }

    func testNetworkAnchorsDoNotMistakeCredentialsForTheHost() {
        let list = FilterParser.parse("||ads.example.test^")
        let matcher = FilterMatcher(filters: list.effectiveNetwork)
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://ads.example.test:pass@else.test/")!, pageURL: page, type: .image))
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://ads.example.test@else.test/")!, pageURL: page, type: .image))
        XCTAssertTrue(matcher.shouldBlock(URL(string: "https://ads.example.test")!, pageURL: page, type: .image))
    }
}
