import Foundation

/// A user-provided HTTPS search results URL. Exactly one {query} token
/// is allowed, in a query parameter value, never in the destination or key.
public struct CustomSearchTemplate: Sendable {
    public let value: String
    private let components: URLComponents

    private static let placeholder = "{query}"
    private static let marker = "poyoluSearchQueryToken"
    private static let unreserved = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public init?(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 2048,
              !value.contains(where: \.isWhitespace),
              !value.contains("\\"),
              value.components(separatedBy: Self.placeholder).count == 2,
              !value.contains(Self.marker),
              let parsed = URLComponents(string: value.replacingOccurrences(of: Self.placeholder, with: Self.marker)),
              parsed.scheme?.lowercased() == "https",
              let host = parsed.host, !host.isEmpty,
              parsed.user == nil, parsed.password == nil,
              parsed.port.map({ (1...65535).contains($0) }) ?? true,
              let query = parsed.percentEncodedQuery,
              query.components(separatedBy: Self.marker).count == 2,
              let items = parsed.queryItems,
              items.allSatisfy({ !$0.name.contains(Self.marker) }),
              items.filter({ $0.value?.contains(Self.marker) == true }).count == 1,
              parsed.url != nil else { return nil }
        self.value = value
        self.components = parsed
    }

    public func searchURL(for query: String) -> URL? {
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: Self.unreserved),
              let templateQuery = components.percentEncodedQuery else { return nil }
        var result = components
        result.percentEncodedQuery = templateQuery.replacingOccurrences(of: Self.marker, with: encoded)
        return result.url
    }
}
