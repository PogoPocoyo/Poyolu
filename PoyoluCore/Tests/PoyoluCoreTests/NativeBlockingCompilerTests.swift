#if canImport(WebKit)
import Foundation
import WebKit
import XCTest
@testable import PoyoluCore

final class NativeBlockingCompilerTests: XCTestCase {
    @MainActor
    func testWebKitAcceptsRuleBatches() async throws {
        var filters = FilterParser.parse("""
        ||cdn.example.test^$subdocument,domain=news.test|~member.news.test
        ||cdn.example.test/Tracker^$match-case,script,important,third-party
        @@||cdn.example.test/assets.js$script
        @@||news.test/notes^$match-case,document
        @@*$generichide,domain=help.news.test
        ##.sample-ad
        news.test##.inline-ad
        help.news.test#@#.inline-ad
        """)
        filters.append(FilterParser.parse(ProtectionRules.supplemental))
        filters.append(FilterParser.parse("news.test#?#.sponsor:has(img)"))
        let rules = ContentRuleCompiler.compile(filters, disabledSites: ["private.news.test"], chunkSize: 5)
        let store = try XCTUnwrap(WKContentRuleListStore.default())
        XCTAssertGreaterThan(rules.chunks.count, 2)
        for json in rules.chunks {
            let id = "poyolu-test-" + UUID().uuidString
            let compiled: WKContentRuleList = try await withCheckedThrowingContinuation { continuation in
                store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) { list, error in
                    if let list { continuation.resume(returning: list) }
                    else { continuation.resume(throwing: error ?? CocoaError(.featureUnsupported)) }
                }
            }
            XCTAssertEqual(compiled.identifier, id)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.removeContentRuleList(forIdentifier: id) { _ in continuation.resume() }
            }
        }
    }
}
#endif
