import Foundation

/// Limited, one-way Zen export. Never apply a snapshot to the local tab store.
public struct DesktopMirror: Decodable, Sendable {
    public static let filename = "poyolu-zen-tabs.json"
    public static let maxBytes = 2 * 1024 * 1024

    public struct Tab: Decodable, Sendable {
        public let title: String
        public let url: URL

        public init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            let value = try fields.decode(String.self, forKey: .url)
            guard value.utf8.count <= 8192, let url = URL(string: value),
                  let parsed = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = parsed.host, !host.isEmpty, parsed.user == nil, parsed.password == nil else {
                throw MirrorError.invalidSnapshot
            }
            self.url = url
            self.title = String(try fields.decode(String.self, forKey: .title).prefix(500))
        }

        private enum Keys: CodingKey { case title, url }
    }

    public struct Group: Decodable, Sendable {
        public let name: String
        public let tabs: [Tab]
    }

    public let version: Int
    public let capturedAtMs: Int64
    public let groups: [Group]

    public var capturedAt: Date { Date(timeIntervalSince1970: Double(capturedAtMs) / 1000) }

    public static func parse(_ data: Data) throws -> DesktopMirror {
        guard data.count <= maxBytes else { throw MirrorError.invalidSnapshot }
        let snapshot = try JSONDecoder().decode(Self.self, from: data)
        guard snapshot.version == 1, snapshot.capturedAtMs > 0,
              snapshot.capturedAtMs <= 253_402_300_799_000,
              snapshot.groups.count <= 130,
              snapshot.groups.allSatisfy({ !$0.name.isEmpty && $0.name.count <= 161 && $0.tabs.count <= 1500 }),
              snapshot.groups.reduce(0, { $0 + $1.tabs.count }) <= 1500 else { throw MirrorError.invalidSnapshot }
        return snapshot
    }

    public enum MirrorError: Error { case invalidSnapshot }
}
