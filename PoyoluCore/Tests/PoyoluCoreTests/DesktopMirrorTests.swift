import Foundation
import XCTest
@testable import PoyoluCore

final class DesktopMirrorTests: XCTestCase {
    private func snapshot(_ url: String, version: Int = 1) -> Data {
        Data("""
        {"version":\(version),"capturedAtMs":1700000000000,"groups":[
        {"name":"Work","tabs":[{"title":"Example","url":"\(url)"}]}]}
        """.utf8)
    }

    func testReadsSpaceAndTabWithoutOpeningAnything() throws {
        let mirror = try DesktopMirror.parse(snapshot("https://example.org/page#part"))
        XCTAssertEqual(mirror.groups.first?.name, "Work")
        XCTAssertEqual(mirror.groups.first?.tabs.first?.url.host, "example.org")
        XCTAssertEqual(mirror.capturedAt.timeIntervalSince1970, 1700000000)
    }

    func testRejectsUnknownVersionsUnsafeURLsAndOversizedInput() {
        XCTAssertThrowsError(try DesktopMirror.parse(snapshot("https://example.org", version: 2)))
        for url in ["file:///tmp/x", "javascript:alert(1)", "https://name:pass@example.org", "https:///no-host"] {
            XCTAssertThrowsError(try DesktopMirror.parse(snapshot(url)))
        }
        XCTAssertThrowsError(try DesktopMirror.parse(Data(repeating: 0, count: DesktopMirror.maxBytes + 1)))
    }
}
