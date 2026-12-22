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
        var regexes: [NSRegularExpression]?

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
    private var important = Index()
    private var exceptions = Index()
    private var pageAllowlist = Index()
    private let lock = NSLock()

    public init(filters: [NetworkFilter]) {
        for filter in filters {
            if let page = filter.pageException {
                if page == .document { pageAllowlist.add(Entry(filter)) }
            } else if filter.isException {
                exceptions.add(Entry(filter))
            } else if filter.isImportant {
                important.add(Entry(filter))
            } else {
                blocking.add(Entry(filter))
            }
        }
    }

    public var ruleCount: Int { blocking.count + important.count + exceptions.count }

    /// Whether the complete top URL matches a downloaded list's document exception.
    public func allowsPage(_ pageURL: URL) -> Bool {
        guard pageAllowlist.count > 0, let host = pageURL.host else { return false }
        let url = Self.matchableURL(pageURL)
        let lowered = url.lowercased()
        let suffixes = Self.hostSuffixes(SiteKey.normalizedHost(host))
        let grams = pageAllowlist.byGram.isEmpty ? [] : Self.grams(of: lowered)
        lock.lock()
        defer { lock.unlock() }
        return Self.anyMatch(pageAllowlist, suffixes: suffixes, grams: grams) { entry in
            let filter = entry.filter
            if !filter.includeDomains.isEmpty,
               !filter.includeDomains.contains(where: { SiteKey.host(host, belongsTo: $0) }) { return false }
            if filter.excludeDomains.contains(where: { SiteKey.host(host, belongsTo: $0) }) { return false }
            return Self.matchesURL(entry, url, lowered: lowered)
        }
    }

    /// An estimated count: WKWebView does not publicly report actual blocked loads.
    public func shouldBlock(_ url: URL, pageURL: URL, type: FilterResourceType, frame: FilterFrameContext? = nil) -> Bool {
        guard let pageHost = pageURL.host, !allowsPage(pageURL) else { return false }
        let page = SiteKey.normalizedHost(pageHost)
        return matchesResource(url, page: page, site: SiteKey.site(forHost: page), type: type, frame: frame)
    }

    /// A resource message describes a single document. Check its full URL
    /// against the allowlist and compute its site once for the entire batch.
    public func blockedResources(_ resources: [(URL, FilterResourceType)], pageURL: URL) -> [URL] {
        guard !resources.isEmpty, let host = pageURL.host, !allowsPage(pageURL) else { return [] }
        let page = SiteKey.normalizedHost(host)
        let site = SiteKey.site(forHost: page)
        return resources.compactMap { url, type in
            matchesResource(url, page: page, site: site, type: type, frame: nil) ? url : nil
        }
    }

    private func matchesResource(_ url: URL, page: String, site: String, type: FilterResourceType,
                                 frame: FilterFrameContext?) -> Bool {
        guard let rawHost = url.host else { return false }
        let host = SiteKey.normalizedHost(rawHost)
        let urlString = Self.matchableURL(url)
        let lowered = urlString.lowercased()
        let thirdParty = SiteKey.site(forHost: host) != site
        let suffixes = Self.hostSuffixes(host)
        let grams = important.byGram.isEmpty && blocking.byGram.isEmpty && exceptions.byGram.isEmpty
            ? [] : Self.grams(of: lowered)

        lock.lock()
        defer { lock.unlock() }
        func matches(_ entry: Entry) -> Bool {
            let filter = entry.filter
            if let wantsThirdParty = filter.thirdParty, wantsThirdParty != thirdParty { return false }
            if !filter.resourceTypes.isEmpty, !filter.resourceTypes.contains(type) { return false }
            // Resource Timing gives us observed frame URLs as child frames; callers
            // with a known top-frame navigation can pass that explicitly.
            if let wantsFrame = filter.frameContext, wantsFrame != (frame ?? (type == .document ? .childFrame : nil)) { return false }
            if !filter.includeDomains.isEmpty,
               !filter.includeDomains.contains(where: { SiteKey.host(page, belongsTo: $0) }) { return false }
            if filter.excludeDomains.contains(where: { SiteKey.host(page, belongsTo: $0) }) { return false }
            return Self.matchesURL(entry, urlString, lowered: lowered)
        }

        if Self.anyMatch(important, suffixes: suffixes, grams: grams, where: matches) { return true }
        guard Self.anyMatch(blocking, suffixes: suffixes, grams: grams, where: matches) else { return false }
        return !Self.anyMatch(exceptions, suffixes: suffixes, grams: grams, where: matches)
    }

    /// Convenience for callers without the path. Do not use for live page reporting.
    public func shouldBlock(_ url: URL, pageHost: String, type: FilterResourceType) -> Bool {
        var components = URLComponents()
        components.scheme = "https"
        components.host = pageHost
        components.path = "/"
        guard let pageURL = components.url else { return false }
        return shouldBlock(url, pageURL: pageURL, type: type)
    }

    private static func anyMatch(_ index: Index, suffixes: [String], grams: [UInt32], where matches: (Entry) -> Bool) -> Bool {
        guard index.count > 0 else { return false }
        for suffix in suffixes {
            if let list = index.byHost[suffix], list.contains(where: matches) { return true }
        }
        for gram in grams {
            if let list = index.byGram[gram], list.contains(where: matches) { return true }
        }
        return index.unindexed.contains(where: matches)
    }

    private static func matchableURL(_ url: URL) -> String {
        // Foundation (unlike WebKit) can preserve a missing authority slash.
        if url.path.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: true),
           components.percentEncodedPath.isEmpty,
           ["http", "https", "ws", "wss"].contains(components.scheme?.lowercased() ?? "") {
            components.percentEncodedPath = "/"
            return components.string ?? url.absoluteString
        }
        return url.absoluteString
    }

    private static func matchesURL(_ entry: Entry, _ url: String, lowered: String) -> Bool {
        let filter = entry.filter
        if let token = filter.token, !lowered.contains(token) { return false }
        if entry.regexes == nil {
            let options: NSRegularExpression.Options = filter.isCaseSensitive ? [] : .caseInsensitive
            entry.regexes = filter.urlRegexes.compactMap { try? NSRegularExpression(pattern: $0, options: options) }
        }
        let range = NSRange(url.startIndex..., in: url)
        return entry.regexes?.contains { $0.firstMatch(in: url, options: [], range: range) != nil } ?? false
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
