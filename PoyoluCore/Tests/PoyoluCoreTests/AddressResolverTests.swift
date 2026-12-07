import XCTest
@testable import PoyoluCore

final class AddressResolverTests: XCTestCase {
    private func resolve(_ text: String) -> AddressInput? {
        AddressResolver.resolve(text, engine: .duckDuckGo)
    }

    private func assertURL(_ text: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        guard case .url(let url)? = resolve(text) else {
            return XCTFail("Expected \(text) to be a URL, got \(String(describing: resolve(text)))", file: file, line: line)
        }
        XCTAssertEqual(url.absoluteString, expected, file: file, line: line)
    }

    private func assertSearch(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        guard case .search(let query, let url)? = resolve(text) else {
            return XCTFail("Expected \(text) to be a search, got \(String(describing: resolve(text)))", file: file, line: line)
        }
        XCTAssertEqual(query, text.trimmingCharacters(in: .whitespacesAndNewlines), file: file, line: line)
        XCTAssertEqual(url.host, "duckduckgo.com", file: file, line: line)
    }

    func testEmptyInputIsIgnored() {
        XCTAssertNil(resolve(""))
        XCTAssertNil(resolve("   \n "))
    }

    func testExplicitWebURLs() {
        assertURL("https://example.com", "https://example.com")
        assertURL("http://example.com/a?b=c#d", "http://example.com/a?b=c#d")
        assertURL("  HTTPS://Example.com/path  ", "HTTPS://Example.com/path")
        assertURL("about:blank", "about:blank")
    }

    func testBareDomainsGetHTTPS() {
        assertURL("example.com", "https://example.com")
        assertURL("www.example.co.uk/path?q=1", "https://www.example.co.uk/path?q=1")
        assertURL("sub-domain.example.org:8443/x", "https://sub-domain.example.org:8443/x")
        assertURL("xn--bcher-kva.example", "https://xn--bcher-kva.example")
    }

    func testLocalAddressesGetHTTP() {
        assertURL("localhost", "http://localhost")
        assertURL("localhost:8080/admin", "http://localhost:8080/admin")
        assertURL("192.168.1.1", "http://192.168.1.1")
        assertURL("10.0.0.2:3000", "http://10.0.0.2:3000")
        assertURL("[::1]:8080", "http://[::1]:8080")
    }

    func testPhrasesAndNonWebInputAreSearches() {
        assertSearch("swift concurrency")
        assertSearch("what is example.com")
        assertSearch("hello")
        assertSearch("3.14")
        assertSearch("1.2.3")
        assertSearch("999.1.1.1")
        assertSearch("example.123")
        assertSearch("-bad.com")
        assertSearch("javascript:alert(1)")
        assertSearch("mailto:someone@example.com")
        assertSearch("user@example.com")
        assertSearch("ftp://example.com")
        assertSearch("file:///etc/passwd")
        assertSearch("https://user:pass@example.com")
        assertSearch("example.com:99999")
    }

    func testSearchQueriesAreEncoded() {
        let url = SearchEngine.google.searchURL(for: "c++ & swift?")
        XCTAssertEqual(url.host, "www.google.com")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery
        XCTAssertEqual(query, "q=c%2B%2B%20%26%20swift?")
        for engine in SearchEngine.allCases {
            XCTAssertNotNil(engine.searchURL(for: "test").host, "\(engine)")
        }
    }

    func testDisplayHostAndStorableURLs() {
        XCTAssertEqual(AddressResolver.displayHost(for: URL(string: "https://www.Example.com/a")), "example.com")
        XCTAssertEqual(AddressResolver.displayHost(for: nil), "")
        XCTAssertTrue(AddressResolver.isStorableWebURL(URL(string: "https://example.com")))
        XCTAssertFalse(AddressResolver.isStorableWebURL(URL(string: "about:blank")))
        XCTAssertFalse(AddressResolver.isStorableWebURL(URL(string: "javascript:alert(1)")))
        XCTAssertFalse(AddressResolver.isStorableWebURL(URL(string: "file:///tmp/x")))
    }
}
