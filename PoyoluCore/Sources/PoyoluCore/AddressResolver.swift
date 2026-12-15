import Foundation

/// Search engines Poyolu can send address-bar queries to.
public enum SearchEngine: String, Codable, CaseIterable, Sendable {
    case duckDuckGo
    case startpage
    case brave
    case ecosia
    case kagi
    case google
    case bing
    case custom

    public var displayName: String {
        switch self {
        case .duckDuckGo: return "DuckDuckGo"
        case .google: return "Google"
        case .bing: return "Bing"
        case .startpage: return "Startpage"
        case .ecosia: return "Ecosia"
        case .brave: return "Brave Search"
        case .kagi: return "Kagi"
        case .custom: return "Custom search"
        }
    }

    var baseURL: String {
        switch self {
        case .duckDuckGo: return "https://duckduckgo.com/"
        case .google: return "https://www.google.com/search"
        case .bing: return "https://www.bing.com/search"
        case .startpage: return "https://www.startpage.com/do/search"
        case .ecosia: return "https://www.ecosia.org/search"
        case .brave: return "https://search.brave.com/search"
        case .kagi: return "https://kagi.com/search"
        case .custom: return SearchEngine.duckDuckGo.baseURL
        }
    }

    /// Builds the results URL for `query`.
    public func searchURL(for query: String, customTemplate: String? = nil) -> URL {
        if self == .custom, let customTemplate,
           let url = CustomSearchTemplate(customTemplate)?.searchURL(for: query) { return url }
        var components = URLComponents(string: baseURL)!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        // URLComponents leaves "+" alone, but search engines read it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?
            .replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }
}

/// What the address bar decided to do with the text the user typed.
public enum AddressInput: Equatable, Sendable {
    case url(URL)
    case search(query: String, url: URL)

    public var url: URL {
        switch self {
        case .url(let url): return url
        case .search(_, let url): return url
        }
    }
}

/// Decides whether address-bar text is a web address or a search.
///
/// The rules are deliberately conservative: anything that does not clearly
/// look like a web address becomes a search, so typing a phrase never
/// navigates somewhere unexpected.
public enum AddressResolver {
    /// Schemes the address bar will navigate to directly.
    public static let navigableSchemes: Set<String> = ["http", "https"]

    public static func resolve(_ rawInput: String, engine: SearchEngine, customTemplate: String? = nil) -> AddressInput? {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        if input.lowercased() == "about:blank" {
            return .url(URL(string: "about:blank")!)
        }

        if let explicit = explicitURL(input) {
            return .url(explicit)
        }

        if let implied = impliedWebURL(input) {
            return .url(implied)
        }

        return .search(query: input, url: engine.searchURL(for: input, customTemplate: customTemplate))
    }

    /// Input that already names http:// or https://.
    static func explicitURL(_ input: String) -> URL? {
        guard input.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil,
              !input.contains(where: \.isWhitespace),
              let components = URLComponents(string: input),
              let scheme = components.scheme?.lowercased(),
              navigableSchemes.contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil
        else { return nil }
        return components.url
    }

    /// Input such as "example.com/path", "localhost:8080" or "192.168.1.1".
    static func impliedWebURL(_ input: String) -> URL? {
        guard !input.contains(where: \.isWhitespace) else { return nil }
        // A scheme-like prefix ("mailto:", "javascript:") is never treated as a
        // web address. "host:port" is handled below.
        if input.contains("@") { return nil }

        let hostAndPort: Substring
        if let end = input.firstIndex(where: { "/?#".contains($0) }) {
            hostAndPort = input[..<end]
        } else {
            hostAndPort = input[...]
        }
        guard let (host, port) = splitHostPort(String(hostAndPort)) else { return nil }
        if let port, !(1...65535).contains(port) { return nil }

        let scheme: String
        if host.lowercased() == "localhost" || isIPv4(host) || host.hasPrefix("[") {
            scheme = "http"
        } else if looksLikeDomain(host) {
            scheme = "https"
        } else {
            return nil
        }

        guard let components = URLComponents(string: "\(scheme)://\(input)"),
              components.host != nil
        else { return nil }
        return components.url
    }

    static func splitHostPort(_ value: String) -> (String, Int?)? {
        if value.hasPrefix("[") {
            // Bracketed IPv6 literal, optionally with a port.
            guard let close = value.firstIndex(of: "]") else { return nil }
            let host = String(value[...close])
            let rest = value[value.index(after: close)...]
            if rest.isEmpty { return (host, nil) }
            guard rest.hasPrefix(":"), let port = Int(rest.dropFirst()) else { return nil }
            return (host, port)
        }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 1:
            return (value, nil)
        case 2:
            guard let port = Int(parts[1]) else { return nil }
            return (String(parts[0]), port)
        default:
            return nil
        }
    }

    static func isIPv4(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return false }
        return octets.allSatisfy { octet in
            guard !octet.isEmpty, octet.count <= 3, octet.allSatisfy(\.isASCIIDigit),
                  let value = Int(octet) else { return false }
            return value <= 255
        }
    }

    static func looksLikeDomain(_ host: String) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, host.count <= 253 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63,
                  label.first != "-", label.last != "-",
                  label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" })
            else { return false }
        }
        let tld = labels.last!.lowercased()
        if tld.hasPrefix("xn--") { return tld.count > 4 }
        return tld.count >= 2 && tld.allSatisfy(\.isLetter)
    }

    /// A short, human-readable site name for a URL ("www." dropped).
    public static func displayHost(for url: URL?) -> String {
        guard let host = url?.host, !host.isEmpty else { return "" }
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    /// Whether a URL may be stored in pins, sessions or backups.
    public static func isStorableWebURL(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(),
              navigableSchemes.contains(scheme),
              let host = url.host, !host.isEmpty
        else { return false }
        return true
    }
}

extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
}
