import Foundation
import XCTest
@testable import PoyoluCore

final class PairedTabTests: XCTestCase {
    private let token = String(repeating: "Z", count: 43)

    func testTailscalePairingStripsSecretFromOrigin() {
        let pair = TabPairing(" https://arch.example.ts.net/#" + token + "\n")
        XCTAssertEqual(pair?.origin.absoluteString, "https://arch.example.ts.net/")
        XCTAssertEqual(pair?.code, token)
    }

    func testPairingRejectsUntrustedOriginAndInvalidCode() {
        for host in ["http://arch.example.ts.net/", "https://arch.example.ts.net.evil.test/",
                     "https://arch.example.ts.net@evil.test/", "https://evil@arch.example.ts.net/",
                     "https://arch.example.ts.net:123/", "https://arch.example.ts.net/?other=1",
                     "https://arch.example.ts.net/alt/"] {
            XCTAssertNil(TabPairing(host + "#" + token), host)
        }
        XCTAssertNil(TabPairing("https://arch.example.ts.net/#short"))
        XCTAssertNil(TabPairing("https://arch.example.ts.net/#" + token + "%0A"))
    }

    func testOnlyNormalHTTPURLsAndBoundedTitles() throws {
        XCTAssertNil(PairedTab(url: try XCTUnwrap(URL(string: "javascript:alert(1)")), title: "Test"))
        XCTAssertNil(PairedTab(url: try XCTUnwrap(URL(string: "https://jill:secret@example.org")), title: "Test"))
        let url = try XCTUnwrap(URL(string: "https://example.org/abc?#anchor"))
        let link = try XCTUnwrap(PairedTab(url: url, title: String(repeating: "🌻", count: 201)))
        XCTAssertEqual(link.title.count, 200)
        XCTAssertEqual(try JSONDecoder().decode(PairedTab.self, from: JSONEncoder().encode(link)), link)
    }
}
