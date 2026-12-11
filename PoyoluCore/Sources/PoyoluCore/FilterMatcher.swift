import Foundation

/// Evaluates network filters against a URL in Swift. WebKit does the real
/// blocking; this is used to count what a page tried to load that the
/// rules block (WebKit has no public API that reports blocked requests).
///
/// Built for big lists (EasyList and friends add up to ~100,000 filters):
/// - Filters anchored to a host ("||ads.example.com^") are indexed by host.
/// - Every other filter is indexed by one four-letter piece of its literal
///   text, so a URL is only checked against the filters whose piece it
///   contains, instead of against every generic filter.
/// - Regular expressions are compiled the first time a filter is a real
///   candidate, not up front. Most filters never are.
public final class FilterMatcher: @unchecked Sendable {
    final class Entry {
        let filter: NetworkFilter
        var regex: NSRegularExpression?
        var regexFailed = false

        init(_ filter: NetworkFilter) { self.filter = filter }
    }

    /// One group of filters (blocking or exceptions), indexed for lookup.
    struct Index {
        var byHost: [String: [Entry]] = [:]
        var byGram: [UInt32: [Entry]] = [:]
        /// Filters with no host anchor and no literal text of four letters.
        var unindexed: [Entry] = []
        var count = 0

        mutating func add(_ entry: Entry) {
            count += 1
            if let host = entry.filter.anchorHost {
                byHost[host, default: []].append(entry)
                return
            }
            guard let token = entry.filter.token, token.utf8.count >= 4 else {
                unindexed.append(entry)
                return
            }
            // Pick the piece of the token whose bucket is smallest so far, which
            // spreads common pieces ("/ads", "html") across rarer ones.
            let bytes = Array(token.utf8)
            var best: UInt32 = FilterMatcher.gram(bytes, at: 0)
            var bestSize = byGram[best]?.count ?? 0
            if bestSize > 0, bytes.count > 4 {
                for start in 1...(bytes.count - 4) {
                    let key = FilterMatcher.gram(bytes, at: start)
                    let size = byGram[key]?.count ?? 0
                    if size < bestSize {
                        best = key
                        bestSize = size
                        if size == 0 { break }
                    }
                }
            }
            byGram[best, default: []].append(entry)
        }
    }

    private var blocking = Index()
    private var exceptions = Index()
    private var pageAllowlist: Set<String> = []
    private let lock = NSLock()

    public init(filters: [NetworkFilter]) {
        for filter in filters {
            if filter.isPageAllowlist {
                for domain in filter.includeDomains { pageAllowlist.insert(SiteKey.normalizedHost(domain)) }
                continue
            }
            if filter.isException {
                exceptions.add(Entry(filter))
            } else {
                blocking.add(Entry(filter))
            }
        }
    }

    public var ruleCount: Int { blocking.count + exceptions.count }

    /// Whether a request for `url` from a page on `pageHost` would be blocked.
    public func shouldBlock(_ url: URL, pageHost: String, type: FilterResourceType) -> Bool {
        guard let rawHost = url.host else { return false }
        let host = rawHost.lowercased()
        let page = SiteKey.normalizedHost(pageHost)
        if !pageAllowlist.isEmpty, Self.hostSuffixes(page).contains(where: pageAllowlist.contains) { return false }

        let urlString = url.absoluteString
        let lowered = urlString.lowercased()
        let thirdParty = SiteKey.site(forHost: host) != SiteKey.site(forHost: page)
        let suffixes = Self.hostSuffixes(host)
        let grams = Self.grams(of: lowered)

        lock.lock()
        defer { lock.unlock() }
        func matches(_ entry: Entry) -> Bool {
            let filter = entry.filter
            if let token = filter.token, !lowered.contains(token) { return false }
            if let wantsThirdParty = filter.thirdParty, wantsThirdParty != thirdParty { return false }
            if !filter.resourceTypes.isEmpty, !filter.resourceTypes.contains(type) { return false }
            if !filter.includeDomains.isEmpty,
               !filter.includeDomains.contains(where: { SiteKey.host(page, belongsTo: $0) }) { return false }
            if filter.excludeDomains.contains(where: { SiteKey.host(page, belongsTo: $0) }) { return false }
            guard let regex = Self.regex(for: entry) else { return false }
            let range = NSRange(urlString.startIndex..., in: urlString)
            return regex.firstMatch(in: urlString, options: [], range: range) != nil
        }

        func anyMatch(_ index: Index) -> Bool {
            for suffix in suffixes {
                if let list = index.byHost[suffix], list.contains(where: matches) { return true }
            }
            for gram in grams {
                if let list = index.byGram[gram], list.contains(where: matches) { return true }
            }
            return index.unindexed.contains(where: matches)
        }

        guard anyMatch(blocking) else { return false }
        return !anyMatch(exceptions)
    }

    private static func regex(for entry: Entry) -> NSRegularExpression? {
        if let regex = entry.regex { return regex }
        if entry.regexFailed { return nil }
        guard let regex = try? NSRegularExpression(pattern: entry.filter.urlRegex, options: [.caseInsensitive]) else {
            entry.regexFailed = true
            return nil
        }
        entry.regex = regex
        return regex
    }

    @inline(__always)
    static func gram(_ bytes: [UInt8], at start: Int) -> UInt32 {
        UInt32(bytes[start]) << 24 | UInt32(bytes[start + 1]) << 16 | UInt32(bytes[start + 2]) << 8 | UInt32(bytes[start + 3])
    }

    /// Every distinct four-byte piece of a (lowercased) string.
    static func grams(of text: String) -> [UInt32] {
        let bytes = Array(text.utf8)
        guard bytes.count >= 4 else { return [] }
        var seen = Set<UInt32>(minimumCapacity: bytes.count)
        var result: [UInt32] = []
        result.reserveCapacity(bytes.count)
        var key = UInt32(bytes[0]) << 16 | UInt32(bytes[1]) << 8 | UInt32(bytes[2])
        for index in 3..<bytes.count {
            key = key << 8 | UInt32(bytes[index])
            if seen.insert(key).inserted { result.append(key) }
        }
        return result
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
