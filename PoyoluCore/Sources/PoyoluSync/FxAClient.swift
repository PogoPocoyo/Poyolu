import Crypto
import Foundation

// MARK: - Configuration

/// Where Poyolu talks to Mozilla accounts and Sync.
public struct FxAConfig: Equatable, Sendable {
    /// The OAuth client Poyolu signs in as.
    ///
    /// Mozilla only issues sync-capable client IDs on request, so this is
    /// Firefox desktop's public client ID (the same approach Z Browser takes),
    /// chosen by the user for personal use. Mozilla sees these sign-ins as
    /// Firefox and could stop accepting them. Swap it here if Mozilla issues
    /// Poyolu its own ID.
    public static let defaultClientID = "5882386c6d801776"
    public static let webChannelRedirect = "urn:ietf:wg:oauth:2.0:oob:oauth-redirect-webchannel"
    public static let oldSyncScope = "https://identity.mozilla.com/apps/oldsync"

    public var clientID: String
    public var contentURL: URL
    public var authURL: URL
    public var profileURL: URL
    public var tokenServerURL: URL

    public static let production = FxAConfig(
        clientID: defaultClientID,
        contentURL: URL(string: "https://accounts.firefox.com")!,
        authURL: URL(string: "https://api.accounts.firefox.com/v1")!,
        profileURL: URL(string: "https://profile.accounts.firefox.com/v1")!,
        tokenServerURL: URL(string: "https://token.services.mozilla.com/1.0/sync/1.5")!
    )

    public init(clientID: String, contentURL: URL, authURL: URL, profileURL: URL, tokenServerURL: URL) {
        self.clientID = clientID
        self.contentURL = contentURL
        self.authURL = authURL
        self.profileURL = profileURL
        self.tokenServerURL = tokenServerURL
    }
}

// MARK: - Transport

public struct HTTPRequest: Equatable, Sendable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(method: String, url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct HTTPResponse: Sendable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers.first { $0.key.lowercased() == name.lowercased() }?.value
    }
}

/// Sends HTTP requests. The app uses URLSession; tests use a fake.
public protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

public enum FxAError: Error, Equatable, CustomStringConvertible {
    case http(status: Int, message: String)
    case invalidResponse(String)
    case stateMismatch
    case missingScopedKey
    case notSignedIn
    case conflict

    public var description: String {
        switch self {
        case .http(let status, let message): return "Server error \(status): \(message)"
        case .invalidResponse(let what): return "Unexpected response (\(what))."
        case .stateMismatch: return "The sign-in response didn't match this sign-in attempt."
        case .missingScopedKey: return "Mozilla didn't provide the Sync key. Make sure Sync is turned on for this account."
        case .notSignedIn: return "Not signed in."
        case .conflict: return "The record changed on the server."
        }
    }
}

func jsonObject(_ data: Data, _ what: String) throws -> [String: Any] {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw FxAError.invalidResponse(what)
    }
    return object
}

func checked(_ response: HTTPResponse) throws -> HTTPResponse {
    guard (200..<300).contains(response.status) else {
        let message = (try? jsonObject(response.body, "error"))?["message"] as? String
            ?? String(decoding: response.body.prefix(200), as: UTF8.self)
        throw FxAError.http(status: response.status, message: message)
    }
    return response
}

func jsonRequest(_ method: String, _ url: URL, body: [String: Any]? = nil, bearer: String? = nil) throws -> HTTPRequest {
    var headers = ["Accept": "application/json"]
    if let bearer { headers["Authorization"] = "Bearer \(bearer)" }
    var data: Data?
    if let body {
        headers["Content-Type"] = "application/json"
        data = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }
    return HTTPRequest(method: method, url: url, headers: headers, body: data)
}

// MARK: - Account state

/// Everything Poyolu keeps about a signed-in account. The app stores this in
/// the Keychain (it holds secrets) and never in backups or logs.
public struct FxAAccountState: Codable, Equatable, Sendable {
    public var refreshToken: String
    /// The 64-byte oldsync scoped key, base64url.
    public var syncKey: String
    public var syncKeyID: String
    public var email: String?
    public var displayName: String?
    public var deviceID: String?
    /// Send Tab receiving keys (P-256 private key raw bytes and auth secret), base64url.
    public var sendTabPrivateKey: String
    public var sendTabAuthSecret: String
    /// Index of the next device command to fetch.
    public var commandIndex: Int

    public init(refreshToken: String, syncKey: String, syncKeyID: String, email: String? = nil,
                displayName: String? = nil, deviceID: String? = nil,
                sendTabPrivateKey: String, sendTabAuthSecret: String, commandIndex: Int = 0) {
        self.refreshToken = refreshToken
        self.syncKey = syncKey
        self.syncKeyID = syncKeyID
        self.email = email
        self.displayName = displayName
        self.deviceID = deviceID
        self.sendTabPrivateKey = sendTabPrivateKey
        self.sendTabAuthSecret = sendTabAuthSecret
        self.commandIndex = commandIndex
    }

    public func syncKeyBundle() throws -> SyncKeyBundle {
        guard let key = Base64URL.decode(syncKey) else { throw FxAError.missingScopedKey }
        return try SyncKeyBundle(scopedKey: key)
    }
}

// MARK: - OAuth sign-in

/// One sign-in attempt: the ephemeral key for receiving the Sync key, PKCE
/// and state. Created when the sign-in page opens.
public struct FxASignInAttempt: Sendable, Identifiable {
    public let state: String
    public var id: String { state }
    public let pkce: PKCE
    public let keyPair: P256.KeyAgreement.PrivateKey

    public init(state: String = Base64URL.encode(.random(count: 16)), pkce: PKCE = PKCE(),
                keyPair: P256.KeyAgreement.PrivateKey = P256.KeyAgreement.PrivateKey()) {
        self.state = state
        self.pkce = pkce
        self.keyPair = keyPair
    }

    public func authorizationURL(config: FxAConfig, email: String? = nil) -> URL {
        let jwk = P256Coding.jwk(keyPair.publicKey)
        let jwkData = (try? JSONSerialization.data(withJSONObject: jwk, options: [.sortedKeys])) ?? Data()
        // "oauth", as Firefox desktop opens it (FxAccountsConfig
        // promiseOAuthURI). The older "authorization" route fills in the
        // client's registered redirect_uri, the WebChannel URN, which the
        // accounts site's own check then refuses ("IsFxaRedirectUri").
        var components = URLComponents(url: config.contentURL.appendingPathComponent("oauth"), resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "scope", value: "profile \(FxAConfig.oldSyncScope)"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "keys_jwk", value: Base64URL.encode(jwkData)),
            // No redirect_uri: accounts.firefox.com now only accepts a URL
            // (or the pairing URN) there and answered the WebChannel URN
            // with "Bad Request: Invalid Query Parameters". Left out, it
            // falls back to the client's registered redirect, which for
            // this client is the WebChannel one.
            URLQueryItem(name: "context", value: "oauth_webchannel_v1"),
            URLQueryItem(name: "service", value: "sync"),
            URLQueryItem(name: "action", value: "email"),
            URLQueryItem(name: "entrypoint", value: "poyolu"),
        ]
        if let email { items.append(URLQueryItem(name: "email", value: email)) }
        components.queryItems = items
        return components.url!
    }
}

/// The accounts website talks to the browser through "WebChannel" events.
/// Poyolu answers the questions the page asks and picks up the OAuth code.
public enum FxAWebChannel {
    public static let channelID = "account_updates"

    public enum Outcome: Equatable, Sendable {
        /// Reply to the page with this JSON (the detail of a WebChannelMessageToContent event).
        case reply(String)
        /// The user finished signing in.
        case oauthCode(code: String, state: String, declinedEngines: [String])
        case ignored
    }

    /// Engines offered on the "choose what to sync" screen.
    public static let engines = ["bookmarks", "history", "passwords", "tabs", "addons", "prefs", "spaces"]

    public static func handle(_ detail: String) -> Outcome {
        guard let data = detail.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["id"] as? String == channelID,
              let message = object["message"] as? [String: Any],
              let command = message["command"] as? String
        else { return .ignored }
        let messageID = message["messageId"]
        let payload = message["data"] as? [String: Any] ?? [:]

        func reply(_ data: [String: Any]) -> Outcome {
            var response: [String: Any] = ["command": command, "data": data]
            if let messageID { response["messageId"] = messageID }
            let envelope: [String: Any] = ["id": channelID, "message": response]
            let json = (try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])) ?? Data()
            return .reply(String(decoding: json, as: UTF8.self))
        }

        switch command {
        case "fxaccounts:fxa_status":
            return reply([
                "signedInUser": NSNull(),
                "clientId": FxAConfig.defaultClientID,
                "capabilities": [
                    "multiService": true,
                    "pairing": false,
                    "choose_what_to_sync": true,
                    "engines": engines,
                ] as [String: Any],
            ])
        case "fxaccounts:can_link_account":
            return reply(["ok": true])
        case "fxaccounts:oauth_login":
            guard let code = payload["code"] as? String, let state = payload["state"] as? String else { return .ignored }
            return .oauthCode(code: code, state: state, declinedEngines: payload["declinedSyncEngines"] as? [String] ?? [])
        default:
            return .ignored
        }
    }
}

// MARK: - Client

public struct FxAClient: Sendable {
    public let config: FxAConfig
    public let transport: HTTPTransport

    public init(config: FxAConfig = .production, transport: HTTPTransport) {
        self.config = config
        self.transport = transport
    }

    /// Exchanges the OAuth code for tokens and unwraps the Sync key.
    public func completeSignIn(code: String, state: String, attempt: FxASignInAttempt) async throws -> FxAAccountState {
        guard state == attempt.state else { throw FxAError.stateMismatch }
        let request = try jsonRequest("POST", config.authURL.appendingPathComponent("oauth/token"), body: [
            "client_id": config.clientID,
            "grant_type": "authorization_code",
            "code": code,
            "code_verifier": attempt.pkce.verifier,
        ])
        let response = try jsonObject(try checked(await transport.send(request)).body, "token")
        guard let refreshToken = response["refresh_token"] as? String else { throw FxAError.invalidResponse("refresh_token") }
        guard let keysJWE = response["keys_jwe"] as? String else { throw FxAError.missingScopedKey }
        let keys = try jsonObject(try JWE.decrypt(keysJWE, with: attempt.keyPair), "keys")
        guard let oldSync = keys[FxAConfig.oldSyncScope] as? [String: Any],
              let k = oldSync["k"] as? String, let kid = oldSync["kid"] as? String,
              Base64URL.decode(k)?.count == 64
        else { throw FxAError.missingScopedKey }

        let sendTabKey = P256.KeyAgreement.PrivateKey()
        var state = FxAAccountState(refreshToken: refreshToken, syncKey: k, syncKeyID: kid,
                                    sendTabPrivateKey: Base64URL.encode(sendTabKey.rawRepresentation),
                                    sendTabAuthSecret: Base64URL.encode(.random(count: 16)))
        if let access = response["access_token"] as? String,
           let profile = try? await fetchProfile(accessToken: access) {
            state.email = profile.email
            state.displayName = profile.displayName
        }
        return state
    }

    public struct AccessToken: Sendable {
        public var token: String
        public var expiresAt: Date
    }

    public func accessToken(for account: FxAAccountState, scope: String = "profile \(FxAConfig.oldSyncScope)") async throws -> AccessToken {
        let request = try jsonRequest("POST", config.authURL.appendingPathComponent("oauth/token"), body: [
            "client_id": config.clientID,
            "grant_type": "refresh_token",
            "refresh_token": account.refreshToken,
            "scope": scope,
        ])
        let response = try jsonObject(try checked(await transport.send(request)).body, "token")
        guard let token = response["access_token"] as? String else { throw FxAError.invalidResponse("access_token") }
        let expires = (response["expires_in"] as? Double) ?? 3600
        return AccessToken(token: token, expiresAt: Date().addingTimeInterval(expires - 60))
    }

    public struct Profile: Sendable {
        public var email: String?
        public var displayName: String?
    }

    public func fetchProfile(accessToken: String) async throws -> Profile {
        let request = try jsonRequest("GET", config.profileURL.appendingPathComponent("profile"), bearer: accessToken)
        let object = try jsonObject(try checked(await transport.send(request)).body, "profile")
        return Profile(email: object["email"] as? String, displayName: object["displayName"] as? String)
    }

    /// Revokes the refresh token (and with it the device record).
    public func signOut(_ account: FxAAccountState) async {
        if let request = try? jsonRequest("POST", config.authURL.appendingPathComponent("oauth/destroy"), body: [
            "client_id": config.clientID, "token": account.refreshToken,
        ]) {
            _ = try? await transport.send(request)
        }
    }

    // MARK: Devices and Send Tab

    public struct Device: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var type: String
        public var isCurrentDevice: Bool
        public var lastAccess: Date?
        /// The encrypted Send Tab keys, if the device can receive tabs.
        public var sendTabKeys: String?

        public init(id: String, name: String, type: String, isCurrentDevice: Bool, lastAccess: Date?, sendTabKeys: String?) {
            self.id = id
            self.name = name
            self.type = type
            self.isCurrentDevice = isCurrentDevice
            self.lastAccess = lastAccess
            self.sendTabKeys = sendTabKeys
        }
    }

    /// Registers or updates Poyolu as a device that can receive tabs.
    @discardableResult
    public func registerDevice(_ account: FxAAccountState, name: String) async throws -> String {
        let keys = try SendTab.publicKeysCommandValue(account: account)
        var body: [String: Any] = [
            "name": name,
            "type": "mobile",
            "availableCommands": [SendTab.command: keys],
        ]
        if let id = account.deviceID { body["id"] = id }
        let request = try jsonRequest("POST", config.authURL.appendingPathComponent("account/device"), body: body,
                                      bearer: account.refreshToken)
        let object = try jsonObject(try checked(await transport.send(request)).body, "device")
        guard let id = object["id"] as? String else { throw FxAError.invalidResponse("device id") }
        return id
    }

    public func devices(_ account: FxAAccountState) async throws -> [Device] {
        let request = try jsonRequest("GET", config.authURL.appendingPathComponent("account/devices"), bearer: account.refreshToken)
        let response = try checked(await transport.send(request))
        guard let list = try? JSONSerialization.jsonObject(with: response.body) as? [[String: Any]] else {
            throw FxAError.invalidResponse("devices")
        }
        return list.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            let commands = item["availableCommands"] as? [String: String] ?? [:]
            return Device(id: id, name: item["name"] as? String ?? "Unnamed device",
                          type: item["type"] as? String ?? "desktop",
                          isCurrentDevice: item["isCurrentDevice"] as? Bool ?? false,
                          lastAccess: (item["lastAccessTime"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) },
                          sendTabKeys: commands[SendTab.command])
        }
    }

    /// Sends a tab to another device. Only ever called for a tab the user
    /// chose to send; Private tabs are refused by the app before this.
    public func sendTab(title: String, url: URL, to device: Device, account: FxAAccountState) async throws {
        guard let keys = device.sendTabKeys else { throw FxAError.invalidResponse("device can't receive tabs") }
        let encrypted = try SendTab.encryptTab(title: title, url: url, targetKeys: keys, account: account)
        let request = try jsonRequest("POST", config.authURL.appendingPathComponent("account/devices/invoke_command"), body: [
            "target": device.id,
            "command": SendTab.command,
            "payload": ["encrypted": encrypted],
        ], bearer: account.refreshToken)
        _ = try checked(await transport.send(request))
    }

    /// Fetches tabs sent to this device since the last check.
    public func receiveTabs(_ account: FxAAccountState) async throws -> (tabs: [SendTab.Entry], nextIndex: Int) {
        var components = URLComponents(url: config.authURL.appendingPathComponent("account/device/commands"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "index", value: String(account.commandIndex)),
                                 URLQueryItem(name: "limit", value: "50")]
        let request = try jsonRequest("GET", components.url!, bearer: account.refreshToken)
        let object = try jsonObject(try checked(await transport.send(request)).body, "commands")
        var tabs: [SendTab.Entry] = []
        var index = account.commandIndex
        for message in object["messages"] as? [[String: Any]] ?? [] {
            if let messageIndex = message["index"] as? Int { index = max(index, messageIndex + 1) }
            guard let data = message["data"] as? [String: Any],
                  data["command"] as? String == SendTab.command,
                  let payload = data["payload"] as? [String: Any],
                  let encrypted = payload["encrypted"] as? String,
                  let entries = try? SendTab.decryptTabs(encrypted, account: account)
            else { continue }
            tabs += entries
        }
        return (tabs, index)
    }
}

// MARK: - Send Tab payloads

public enum SendTab {
    public static let command = "https://identity.mozilla.com/cmd/open-uri"

    public struct Entry: Codable, Equatable, Sendable {
        public var title: String
        public var url: String

        public init(title: String, url: String) {
            self.title = title
            self.url = url
        }
    }

    struct PublicKeys: Codable {
        var publicKey: String
        var authSecret: String
    }

    struct EncryptedKeys: Codable {
        var kid: String
        var IV: String
        var hmac: String
        var ciphertext: String
    }

    struct Payload: Codable {
        var entries: [Entry]
        var flowID: String
        var streamID: String
    }

    /// The value advertised in availableCommands: this device's public Send
    /// Tab keys, encrypted with the account's Sync key so only the user's
    /// own devices can use them.
    public static func publicKeysCommandValue(account: FxAAccountState) throws -> String {
        guard let raw = Base64URL.decode(account.sendTabPrivateKey) else { throw SyncCryptoError.invalidKey }
        let privateKey = try P256Coding.privateKey(raw: raw)
        let keys = PublicKeys(publicKey: Base64URL.encode(privateKey.publicKey.x963Representation),
                              authSecret: account.sendTabAuthSecret)
        let payload = try EncryptedPayload.encrypt(try JSONEncoder().encode(keys), with: account.syncKeyBundle())
        let wrapped = EncryptedKeys(kid: account.syncKeyID, IV: payload.IV, hmac: payload.hmac, ciphertext: payload.ciphertext)
        return String(decoding: try JSONEncoder().encode(wrapped), as: UTF8.self)
    }

    static func targetKeys(_ commandValue: String, account: FxAAccountState) throws -> (publicKey: Data, authSecret: Data) {
        guard let wrapped = try? JSONDecoder().decode(EncryptedKeys.self, from: Data(commandValue.utf8)) else {
            throw SyncCryptoError.malformed("send tab keys")
        }
        let cleartext = try EncryptedPayload(ciphertext: wrapped.ciphertext, IV: wrapped.IV, hmac: wrapped.hmac)
            .decrypt(with: account.syncKeyBundle())
        let keys = try JSONDecoder().decode(PublicKeys.self, from: cleartext)
        guard let publicKey = Base64URL.decode(keys.publicKey), let auth = Base64URL.decode(keys.authSecret) else {
            throw SyncCryptoError.invalidKey
        }
        return (publicKey, auth)
    }

    public static func encryptTab(title: String, url: URL, targetKeys commandValue: String, account: FxAAccountState) throws -> String {
        let keys = try targetKeys(commandValue, account: account)
        let payload = Payload(entries: [Entry(title: title, url: url.absoluteString)],
                              flowID: Base64URL.encode(.random(count: 16)), streamID: Base64URL.encode(.random(count: 16)))
        let encrypted = try WebPushCrypto.encrypt(try JSONEncoder().encode(payload), receiverPublic: keys.publicKey,
                                                  authSecret: keys.authSecret)
        return Base64URL.encode(encrypted)
    }

    public static func decryptTabs(_ encrypted: String, account: FxAAccountState) throws -> [Entry] {
        guard let message = Base64URL.decode(encrypted),
              let raw = Base64URL.decode(account.sendTabPrivateKey),
              let auth = Base64URL.decode(account.sendTabAuthSecret) else { throw SyncCryptoError.invalidBase64 }
        let plaintext = try WebPushCrypto.decrypt(message, privateKey: try P256Coding.privateKey(raw: raw), authSecret: auth)
        return try JSONDecoder().decode(Payload.self, from: plaintext).entries
    }
}
