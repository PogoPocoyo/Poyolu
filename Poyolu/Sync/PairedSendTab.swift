import Foundation
import Observation
import PoyoluCore
import Security

private final class NoSendTabRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection
                    response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor @Observable
final class PairedSendTab {
    private struct Connection: Codable, Equatable { let origin: URL; let token: String }
    private struct Queued: Codable { let link: PairedTab; let created: Date }
    private struct Pair: Encodable { let code: String }
    private struct Token: Decodable { let token: String }
    private struct Inbox: Decodable { let links: [PairedTab] }
    private struct Identifier: Encodable { let id: UUID }
    private enum Failure: Error { case unauthorized, rejected, unavailable, keychain }

    private static let queueKey = "pairedSendTab.outbox.v1"
    private static let life = 7.0 * 24 * 60 * 60
    private static let keychainQuery: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.poyolu.paired-send-tab.v1",
        kSecAttrAccount as String: "desktop"
    ]

    private var connection: Connection?
    private var queue: [Queued] = []
    private(set) var inbox: [PairedTab] = []
    private(set) var busy = false
    private(set) var status: String?
    var paired: Bool { connection != nil }
    var desktop: String { connection?.origin.host ?? "" }
    var pending: Int { queue.count }

    @ObservationIgnored private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 8
        return URLSession(configuration: config, delegate: NoSendTabRedirects(), delegateQueue: nil)
    }()

    init() {
        var query = Self.keychainQuery
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
            connection = try? JSONDecoder().decode(Connection.self, from: data)
        }
        if connection != nil, let data = UserDefaults.standard.data(forKey: Self.queueKey) {
            queue = (try? JSONDecoder().decode([Queued].self, from: data)) ?? []
            prune()
        }
    }

    func pair(_ value: String) async -> Bool {
        guard !busy, !paired else { return false }
        guard let setup = TabPairing(value) else {
            status = "Paste or scan the pairing link from your desktop helper."
            return false
        }
        busy = true
        defer { busy = false }
        do {
            let data = try await request(origin: setup.origin, path: "pair", body: try JSONEncoder().encode(Pair(code: setup.code)))
            let token = try JSONDecoder().decode(Token.self, from: data).token
            guard TabPairing.isToken(token) else { throw Failure.rejected }
            let new = Connection(origin: setup.origin, token: token)
            let encoded = try JSONEncoder().encode(new)
            let updates = [kSecValueData as String: encoded]
            let found = SecItemUpdate(Self.keychainQuery as CFDictionary, updates as CFDictionary)
            if found == errSecItemNotFound {
                var entry = Self.keychainQuery
                entry[kSecValueData as String] = encoded
                entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw Failure.keychain }
            } else if found != errSecSuccess { throw Failure.keychain }
            connection = new
            status = nil
            return true
        } catch {
            status = message(for: error, pairing: true)
            return false
        }
    }

    func disconnect() {
        guard !busy else { return }
        let result = SecItemDelete(Self.keychainQuery as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            status = "Could not remove this connection from Keychain."
            return
        }
        connection = nil
        inbox = []
        queue = []
        status = nil
        saveQueue()
    }

    func send(url: URL, title: String, isPrivate: Bool) async -> String {
        guard paired, !isPrivate, let link = PairedTab(url: url, title: title) else {
            return "This tab can’t be sent."
        }
        prune()
        guard queue.count < 100 else { return "Send Tab outbox is full. Try refreshing first." }
        queue.append(Queued(link: link, created: .now))
        saveQueue()
        await refresh()
        return queue.contains { $0.link.id == link.id } ? "Queued for your PC" : "Sent to your PC"
    }

    func refresh() async {
        guard let connection, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            prune()
            for item in queue {
                _ = try await request(origin: connection.origin, path: "send", token: connection.token,
                                      body: try JSONEncoder().encode(item.link))
                queue.removeAll { $0.link.id == item.link.id }
                saveQueue()
            }
            let data = try await request(origin: connection.origin, path: "inbox", token: connection.token)
            inbox = try JSONDecoder().decode(Inbox.self, from: data).links.filter { PairedTab.allows($0.url) }
            status = nil
        } catch {
            status = message(for: error)
        }
    }

    func dismiss(_ link: PairedTab) async -> Bool {
        guard let connection, !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            _ = try await request(origin: connection.origin, path: "dismiss", token: connection.token,
                                  body: try JSONEncoder().encode(Identifier(id: link.id)))
            inbox.removeAll { $0.id == link.id }
            status = nil
            return true
        } catch {
            status = message(for: error)
            return false
        }
    }

    private func prune() {
        let before = queue.count
        queue.removeAll { Date().timeIntervalSince($0.created) >= Self.life }
        if queue.count != before { saveQueue() }
    }

    private func saveQueue() {
        if queue.isEmpty { UserDefaults.standard.removeObject(forKey: Self.queueKey) }
        else { UserDefaults.standard.set(try? JSONEncoder().encode(queue), forKey: Self.queueKey) }
    }

    private func request(origin: URL, path: String, token: String? = nil, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: origin.appendingPathComponent("v1").appendingPathComponent(path))
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw Failure.unavailable }
        if response.statusCode == 401 { throw Failure.unauthorized }
        if response.statusCode == 400 { throw Failure.rejected }
        guard response.statusCode == 200, data.count <= 1_000_000 else { throw Failure.unavailable }
        return data
    }

    private func message(for error: Error, pairing: Bool = false) -> String {
        switch error as? Failure {
        case .unauthorized: return pairing ? "Pairing code expired or invalid. Generate a fresh one on your PC." :
            "This iPhone is no longer paired. Disconnect here, then pair again."
        case .rejected: return "The helper rejected the link, or the PC inbox is full."
        case .keychain: return "Could not save the connection in Keychain. Generate a fresh pairing code and retry."
        default: return "Can’t reach Send Tab. Make sure Tailscale is connected and the helper is running on your PC."
        }
    }
}
