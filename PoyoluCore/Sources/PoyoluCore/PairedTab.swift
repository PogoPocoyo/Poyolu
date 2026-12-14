import Foundation

public struct TabPairing: Equatable, Sendable {
    public let origin: URL
    public let code: String

    public init?(_ input: String) {
        guard input.utf8.count <= 512,
              var parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", let host = parts.host,
              host.range(of: #"^[a-z0-9-]+(?:\.[a-z0-9-]+)+\.ts\.net$"#, options: .regularExpression) != nil,
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.path == "/",
              let code = parts.percentEncodedFragment, Self.isToken(code) else { return nil }
        parts.fragment = nil
        guard let origin = parts.url else { return nil }
        self.origin = origin
        self.code = code
    }

    public static func isToken(_ value: String) -> Bool {
        value.utf8.count == 43 && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }
}

public struct PairedTab: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let url: URL
    public let title: String

    public init?(id: UUID = UUID(), url: URL, title: String) {
        guard Self.allows(url) else { return nil }
        self.id = id
        self.url = url
        self.title = String(String.UnicodeScalarView(title.unicodeScalars.prefix(200)))
    }

    public static func allows(_ url: URL) -> Bool {
        let serialized = url.absoluteString
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "") &&
            !(url.host ?? "").isEmpty && url.user == nil && url.password == nil &&
            serialized.utf8.count <= 4096 && !serialized.contains("\\") &&
            serialized.utf8.allSatisfy { $0 > 32 && $0 != 127 }
    }
}
