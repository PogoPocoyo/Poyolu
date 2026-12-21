#if canImport(WebKit)
import Foundation
import WebKit
import XCTest
@testable import PoyoluCore

final class NativePrivateSessionTests: XCTestCase {
    @MainActor
    func testWebKitCookieLifetime() async throws {
        var session = PrivateSession<WKWebsiteDataStore>()
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "fixture.example", .path: "/", .name: "test-session", .value: "synthetic"
        ]))

        @MainActor func containsCookie(_ store: WKWebsiteDataStore) async -> Bool {
            await withCheckedContinuation { result in
                store.httpCookieStore.getAllCookies { cookies in
                    result.resume(returning: cookies.contains { $0.name == cookie.name && $0.domain == cookie.domain })
                }
            }
        }

        let isolated = session.store(sharing: false) { .nonPersistent() }
        await isolated.httpCookieStore.setCookie(cookie)
        let separate = session.store(sharing: false) { .nonPersistent() }
        let leaked = await containsCookie(separate)
        XCTAssertFalse(leaked)

        let shared = session.store(sharing: true) { .nonPersistent() }
        XCTAssertFalse(shared.isPersistent)
        XCTAssertFalse(shared === WKWebsiteDataStore.default())
        await shared.httpCookieStore.setCookie(cookie)
        let another = session.store(sharing: true) { .nonPersistent() }
        let signedIn = await containsCookie(another)
        XCTAssertTrue(signedIn)

        let retired = try XCTUnwrap(session.retire())
        let next = session.store(sharing: true) { .nonPersistent() }
        let inherited = await containsCookie(next)
        XCTAssertFalse(inherited)
        await retired.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        let retained = await containsCookie(another)
        XCTAssertFalse(retained)
    }
}
#endif
