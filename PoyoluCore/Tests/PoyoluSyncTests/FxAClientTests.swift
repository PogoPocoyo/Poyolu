import Crypto
import Foundation
import XCTest
@testable import PoyoluSync

/// A scripted transport: answers each request with a handler and records it.
final class MockTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [HTTPRequest] = []
    let handler: @Sendable (HTTPRequest) throws -> HTTPResponse

    init(_ handler: @escaping @Sendable (HTTPRequest) throws -> HTTPResponse) {
        self.handler = handler
    }

    var requests: [HTTPRequest] { lock.withLock { _requests } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock { _requests.append(request) }
        return try handler(request)
    }
}

func json(_ object: Any, status: Int = 200) -> HTTPResponse {
    HTTPResponse(status: status, headers: ["Content-Type": "application/json"],
                 body: try! JSONSerialization.data(withJSONObject: object))
}

func body(_ request: HTTPRequest) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]) ?? [:]
}

func makeAccount(syncKey: Data = .random(count: 64)) -> FxAAccountState {
    FxAAccountState(refreshToken: "refresh", syncKey: Base64URL.encode(syncKey), syncKeyID: "1-abc",
                    sendTabPrivateKey: Base64URL.encode(P256.KeyAgreement.PrivateKey().rawRepresentation),
                    sendTabAuthSecret: Base64URL.encode(.random(count: 16)))
}

final class FxAClientTests: XCTestCase {
    func testAuthorizationURLCarriesPKCEKeysAndClientID() throws {
        let attempt = FxASignInAttempt()
        let url = attempt.authorizationURL(config: .production)
        let items = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!
            .queryItems!.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.host, "accounts.firefox.com")
        XCTAssertEqual(url.path, "/oauth")
        XCTAssertEqual(items["client_id"], FxAConfig.defaultClientID)
        XCTAssertEqual(items["code_challenge"], attempt.pkce.challenge)
        XCTAssertEqual(items["state"], attempt.state)
        XCTAssertEqual(items["context"], "oauth_webchannel_v1")
        XCTAssertTrue(items["scope"]!.contains(FxAConfig.oldSyncScope))
        let jwk = try JSONSerialization.jsonObject(with: Base64URL.decode(items["keys_jwk"]!)!) as! [String: String]
        XCTAssertEqual(jwk["kty"], "EC")
        XCTAssertEqual(jwk["crv"], "P-256")
    }

    /// The rules accounts.firefox.com checks the authorization query
    /// against (fxa-settings OAuthIntegrationData); one broken rule is a
    /// "Bad Request: Invalid Query Parameters" page instead of sign-in.
    func testAuthorizationURLPassesAccountsQueryValidation() {
        let attempt = FxASignInAttempt()
        let url = attempt.authorizationURL(config: .production, email: "someone@example.com")
        let items = Dictionary(uniqueKeysWithValues: URLComponents(url: url, resolvingAgainstBaseURL: false)!
            .queryItems!.map { ($0.name, $0.value ?? "") })
        let urlSafe = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]+$")
        func matches(_ text: String) -> Bool {
            urlSafe.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        // redirect_uri must be a URL or the pairing URN, so it's left out.
        XCTAssertNil(items["redirect_uri"])
        XCTAssertTrue(items["client_id"]!.allSatisfy(\.isHexDigit))
        XCTAssertTrue(["signin", "signup", "email", "force_auth", "pairing"].contains(items["action"]!))
        XCTAssertTrue(["offline", "online"].contains(items["access_type"]!))
        XCTAssertEqual(items["code_challenge_method"], "S256")
        XCTAssertTrue((43...128).contains(items["code_challenge"]!.count))
        XCTAssertTrue(matches(items["keys_jwk"]!))
        XCTAssertFalse(items["scope"]!.isEmpty)
        XCTAssertEqual(items["email"], "someone@example.com")
    }

    func testWebChannelStatusLinkAndLogin() throws {
        let status = FxAWebChannel.handle(#"{"id":"account_updates","message":{"command":"fxaccounts:fxa_status","messageId":"m1","data":{}}}"#)
        guard case .reply(let reply) = status else { return XCTFail("expected reply") }
        let object = try JSONSerialization.jsonObject(with: Data(reply.utf8)) as! [String: Any]
        let message = object["message"] as! [String: Any]
        XCTAssertEqual(message["messageId"] as? String, "m1")
        XCTAssertEqual((message["data"] as! [String: Any])["clientId"] as? String, FxAConfig.defaultClientID)

        guard case .reply = FxAWebChannel.handle(#"{"id":"account_updates","message":{"command":"fxaccounts:can_link_account","messageId":2,"data":{"email":"a@b.c"}}}"#) else {
            return XCTFail("expected reply")
        }
        XCTAssertEqual(FxAWebChannel.handle(#"{"id":"account_updates","message":{"command":"fxaccounts:oauth_login","data":{"code":"c0de","state":"s1","declinedSyncEngines":["addons"]}}}"#),
                       .oauthCode(code: "c0de", state: "s1", declinedEngines: ["addons"]))
        XCTAssertEqual(FxAWebChannel.handle(#"{"id":"other","message":{"command":"fxaccounts:oauth_login"}}"#), .ignored)
        XCTAssertEqual(FxAWebChannel.handle("not json"), .ignored)
    }

    func testCompleteSignInUnwrapsSyncKey() async throws {
        let attempt = FxASignInAttempt()
        let syncKey = Data.random(count: 64)
        let keys = [FxAConfig.oldSyncScope: ["k": Base64URL.encode(syncKey), "kid": "1-xyz", "scope": FxAConfig.oldSyncScope]]
        let jwe = try JWE.encrypt(try JSONSerialization.data(withJSONObject: keys), to: attempt.keyPair.publicKey)
        let transport = MockTransport { request in
            switch request.url.path {
            case "/v1/oauth/token":
                let b = body(request)
                XCTAssertEqual(b["code_verifier"] as? String, attempt.pkce.verifier)
                XCTAssertEqual(b["grant_type"] as? String, "authorization_code")
                return json(["refresh_token": "rt", "access_token": "at", "keys_jwe": jwe, "expires_in": 3600])
            case "/v1/profile":
                XCTAssertEqual(request.headers["Authorization"], "Bearer at")
                return json(["email": "pogo@example.com", "displayName": "Pogo"])
            default:
                return json([:], status: 404)
            }
        }
        let client = FxAClient(transport: transport)
        await XCTAssertThrowsErrorAsync(try await client.completeSignIn(code: "c", state: "wrong", attempt: attempt))
        let account = try await client.completeSignIn(code: "c", state: attempt.state, attempt: attempt)
        XCTAssertEqual(account.refreshToken, "rt")
        XCTAssertEqual(Base64URL.decode(account.syncKey), syncKey)
        XCTAssertEqual(account.syncKeyID, "1-xyz")
        XCTAssertEqual(account.email, "pogo@example.com")
        XCTAssertEqual(try account.syncKeyBundle(), try SyncKeyBundle(scopedKey: syncKey))
    }

    func testCompleteSignInWithoutKeysFails() async {
        let attempt = FxASignInAttempt()
        let client = FxAClient(transport: MockTransport { _ in json(["refresh_token": "rt"]) })
        await XCTAssertThrowsErrorAsync(try await client.completeSignIn(code: "c", state: attempt.state, attempt: attempt)) {
            XCTAssertEqual($0 as? FxAError, .missingScopedKey)
        }
    }

    func testSendTabRoundTripBetweenTwoDevicesOnOneAccount() throws {
        let syncKey = Data.random(count: 64)
        let phone = makeAccount(syncKey: syncKey)
        let desktop = makeAccount(syncKey: syncKey)
        let advertised = try SendTab.publicKeysCommandValue(account: desktop)
        let encrypted = try SendTab.encryptTab(title: "Zen", url: URL(string: "https://zen-browser.app/")!,
                                               targetKeys: advertised, account: phone)
        XCTAssertEqual(try SendTab.decryptTabs(encrypted, account: desktop),
                       [SendTab.Entry(title: "Zen", url: "https://zen-browser.app/")])
        // Another account can't read the advertised keys.
        XCTAssertThrowsError(try SendTab.encryptTab(title: "x", url: URL(string: "https://a.b")!, targetKeys: advertised,
                                                    account: makeAccount()))
        // The wrong device can't read the tab.
        XCTAssertThrowsError(try SendTab.decryptTabs(encrypted, account: phone))
    }

    func testDevicesSendAndReceive() async throws {
        let syncKey = Data.random(count: 64)
        let phone = makeAccount(syncKey: syncKey)
        let desktop = makeAccount(syncKey: syncKey)
        let desktopKeys = try SendTab.publicKeysCommandValue(account: desktop)
        let sent = try SendTab.encryptTab(title: "From PC", url: URL(string: "https://example.com/a")!,
                                          targetKeys: try SendTab.publicKeysCommandValue(account: phone), account: desktop)
        let transport = MockTransport { request in
            XCTAssertEqual(request.headers["Authorization"], "Bearer refresh")
            switch (request.method, request.url.path) {
            case ("GET", "/v1/account/devices"):
                return json([
                    ["id": "pc", "name": "Arch PC", "type": "desktop", "isCurrentDevice": false, "lastAccessTime": 1_700_000_000_000,
                     "availableCommands": [SendTab.command: desktopKeys]],
                    ["id": "me", "name": "Poyolu", "type": "mobile", "isCurrentDevice": true, "availableCommands": [:]],
                ])
            case ("POST", "/v1/account/devices/invoke_command"):
                let b = body(request)
                XCTAssertEqual(b["target"] as? String, "pc")
                let encrypted = (b["payload"] as! [String: Any])["encrypted"] as! String
                XCTAssertEqual(try SendTab.decryptTabs(encrypted, account: desktop).first?.url, "https://example.com/b")
                return json([:])
            case ("GET", "/v1/account/device/commands"):
                XCTAssertTrue(request.url.query!.contains("index=3"))
                return json(["index": 5, "last": true, "messages": [
                    ["index": 4, "data": ["command": SendTab.command, "payload": ["encrypted": sent]]],
                    ["index": 5, "data": ["command": "https://identity.mozilla.com/cmd/close-uri", "payload": [:]]],
                ]])
            case ("POST", "/v1/account/device"):
                let b = body(request)
                XCTAssertEqual(b["type"] as? String, "mobile")
                XCTAssertNotNil((b["availableCommands"] as? [String: String])?[SendTab.command])
                return json(["id": "me"])
            default:
                return json([:], status: 404)
            }
        }
        let client = FxAClient(transport: transport)
        let devices = try await client.devices(phone)
        XCTAssertEqual(devices.map(\.name), ["Arch PC", "Poyolu"])
        XCTAssertNotNil(devices[0].lastAccess)
        try await client.sendTab(title: "B", url: URL(string: "https://example.com/b")!, to: devices[0], account: phone)
        await XCTAssertThrowsErrorAsync(try await client.sendTab(title: "B", url: URL(string: "https://example.com/b")!, to: devices[1], account: phone))

        var receiver = phone
        receiver.commandIndex = 3
        let received = try await client.receiveTabs(receiver)
        XCTAssertEqual(received.tabs, [SendTab.Entry(title: "From PC", url: "https://example.com/a")])
        XCTAssertEqual(received.nextIndex, 6)

        let id = try await client.registerDevice(phone, name: "Poyolu on iPhone")
        XCTAssertEqual(id, "me")
    }

    func testHTTPErrorsSurfaceServerMessage() async {
        let client = FxAClient(transport: MockTransport { _ in json(["message": "Invalid token"], status: 401) })
        await XCTAssertThrowsErrorAsync(try await client.devices(makeAccount())) {
            XCTAssertEqual($0 as? FxAError, .http(status: 401, message: "Invalid token"))
        }
    }
}

func XCTAssertThrowsErrorAsync<T>(_ expression: @autoclosure () async throws -> T, file: StaticString = #filePath,
                                  line: UInt = #line, _ check: (Error) -> Void = { _ in }) async {
    do {
        _ = try await expression()
        XCTFail("Expected an error", file: file, line: line)
    } catch {
        check(error)
    }
}
