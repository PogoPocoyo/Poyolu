import Foundation

/// Evaluates network filters against a URL in Swift. WebKit does the real
/// blocking; this is used to count what a page tried to load that the
/// rules block (WebKit has no public API that reports blocked requests).
public final class FilterMatcher: @unchecked Sendable {
    struct Compiled {
        let filter: NetworkFilter
        let regex: NSRegularExpression
    }

    private var byHost: [String: [Compiled]] = [:]
    private var generic: [Compiled] = []
    private var exceptionsByHost: [String: [Compiled]] = [:]
    private var genericExceptions: [Compiled] = []
    private var pageAllowlist: [String] = []
    private let lock = NSLock()

    public init(filters: [NetworkFilter]) {
        for filter in filters {
            if filter.isPageAllowlist {
                pageAllowlist += filter.includeDomains
                continue
            }
            guard let regex = try? NSRegularExpression(pattern: filter.urlRegex, options: [.caseInsensitive]) else { continue }
            let compiled = Compiled(filter: filter, regex: regex)
            switch (filter.isException, filter.anchorHost) {
            case (false, let host?): byHost[host, default: []].append(compiled)
            case (false, nil): generic.append(compiled)
            case (true, let host?): exceptionsByHost[host, default: []].append(compiled)
            case (true, nil): genericExceptions.append(compiled)
            }
        }
    }

    public var ruleCount: Int {
        byHost.values.reduce(0) { $0 + $1.count } + generic.count
            + exceptionsByHost.values.reduce(0) { $0 + $1.count } + genericExceptions.count
    }

    /// Whether a request for `url` from a page on `pageHost` would be blocked.
    public func shouldBlock(_ url: URL, pageHost: String, type: FilterResourceType) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let host = url.host?.lowercased() else { return false }
        if pageAllowlist.contains(where: { SiteKey.host(pageHost, belongsTo: $0) }) { return false }
        let urlString = url.absoluteString
        let lowered = urlString.lowercased()
        let thirdParty = SiteKey.site(forHost: host) != SiteKey.site(forHost: pageHost)

        func matches(_ candidate: Compiled) -> Bool {
            let filter = candidate.filter
            if let token = filter.token, !lowered.contains(token) { return false }
            if let wantsThirdParty = filter.thirdParty, wantsThirdParty != thirdParty { return false }
            if !filter.resourceTypes.isEmpty, !filter.resourceTypes.contains(type) { return false }
            if !filter.includeDomains.isEmpty,
               !filter.includeDomains.contains(where: { SiteKey.host(pageHost, belongsTo: $0) }) { return false }
            if filter.excludeDomains.contains(where: { SiteKey.host(pageHost, belongsTo: $0) }) { return false }
            let range = NSRange(urlString.startIndex..., in: urlString)
            return candidate.regex.firstMatch(in: urlString, options: [], range: range) != nil
        }

        let suffixes = Self.hostSuffixes(host)
        let blocked = suffixes.contains { (byHost[$0] ?? []).contains(where: matches) } || generic.contains(where: matches)
        guard blocked else { return false }
        let excepted = suffixes.contains { (exceptionsByHost[$0] ?? []).contains(where: matches) }
            || genericExceptions.contains(where: matches)
        return !excepted
    }

    /// "a.b.example.com" → ["a.b.example.com", "b.example.com", "example.com", "com"]
    static func hostSuffixes(_ host: String) -> [String] {
        var result = [host]
        var rest = Substring(host)
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            result.append(String(rest))
        }
        return result
    }
}
