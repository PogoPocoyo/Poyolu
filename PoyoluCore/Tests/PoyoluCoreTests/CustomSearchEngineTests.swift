import Foundation
import XCTest
@testable import PoyoluCore

final class CustomSearchEngineTests: XCTestCase {
    func testOnlyOnePlaceholderInAnHTTPSQueryValue() {
        for invalid in [
            "http://example.com/?q={query}", "https://{query}.example.com/",
            "https://example.com/?{query}=abc", "https://example.com/?q=abc#{query}",
            "https://example.com/?q={query}&other={query}", "https://example.com/?q=missing",
            "https://admin@example.com/?q={query}", "https://example.com:99999/?q={query}"
        ] {
            XCTAssertNil(CustomSearchTemplate(invalid), invalid)
        }
    }

    func testEscapesQueryAndKeepsStaticParametersAndDestination() throws {
        let query = "日本語 + a&b=#?% 🚀"
        let input = try XCTUnwrap(AddressResolver.resolve(
            query, engine: .custom, customTemplate: "https://search.example/path?q={query}&format=web%2Btext#results"
        ))
        let components = try XCTUnwrap(URLComponents(url: input.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "search.example")
        XCTAssertEqual(components.path, "/path")
        XCTAssertEqual(components.queryItems, [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "web+text")
        ])
        XCTAssertEqual(components.fragment, "results")
        XCTAssertTrue(input.url.absoluteString.contains("%2B"))
        XCTAssertEqual(AddressResolver.resolve("https://example.com", engine: .custom), .url(URL(string: "https://example.com")!))
    }

    func testSettingsRoundTripAndInvalidTemplateFallback() throws {
        let settings = BrowserSettings(searchEngine: .custom, customSearchTemplate: "https://example.com/?q={query}")
        XCTAssertEqual(try JSONDecoder().decode(BrowserSettings.self, from: JSONEncoder().encode(settings)), settings)
        let invalid = Data(#"{"searchEngine":"custom","customSearchTemplate":"javascript:bad"}"#.utf8)
        let restored = try JSONDecoder().decode(BrowserSettings.self, from: invalid)
        XCTAssertEqual(restored.searchEngine, .duckDuckGo)
        XCTAssertNil(restored.customSearchTemplate)
        XCTAssertEqual(SearchEngine.custom.searchURL(for: "test", customTemplate: "broken").host, "duckduckgo.com")
    }
}
