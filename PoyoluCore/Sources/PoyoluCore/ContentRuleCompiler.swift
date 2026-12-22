import Foundation

/// Translates supported filters into WebKit's declarative rule lists. A WebKit exception
/// only affects earlier rules in the same list. Each batch retains its entire exception
/// tail even when the caller bisects it to recover from a WebKit compilation failure.
public enum ContentRuleCompiler {
    public static let defaultChunkSize = 40_000
    static let selectorsPerRule = 250

    public struct Batch: Sendable {
        fileprivate var body: ArraySlice<String>
        fileprivate var tail: [String]

        public var bodyCount: Int { body.count }
        public var json: String { "[" + (body.joined(separator: ",")
            + (tail.isEmpty ? "" : "," + tail.joined(separator: ","))) + "]" }

        /// Returns empty instead of compiling a block without its exceptions.
        public func split() -> [Batch] {
            guard body.count > 1 else { return [] }
            let midpoint = body.index(body.startIndex, offsetBy: body.count / 2)
            return [Batch(body: body[..<midpoint], tail: tail), Batch(body: body[midpoint...], tail: tail)]
        }
    }

    public struct Output: Sendable {
        public var batches: [Batch]
        public var ruleCount: Int
        public var chunks: [String] { batches.map(\.json) }
    }

    private typealias Rule = [String: Any]

    private struct DomainScope: Hashable {
        var include: [String]
        var exclude: [String]

        init(_ include: [String], _ exclude: [String]) {
            let included = Set(include)
            let excluded = Set(exclude)
            let surviving = included.filter { domain in !Self.covered(domain, by: excluded) }.sorted()
            self.include = surviving
            if included.isEmpty {
                self.exclude = excluded.sorted()
            } else {
                self.exclude = excluded.filter { domain in Self.covered(domain, by: surviving) }.sorted()
            }
            if !included.isEmpty && self.include.isEmpty {
                // Impossible scope: distinguish it from "any site".
                self.exclude = [""]
            }
        }

        var nothingMatches: Bool { exclude.first == "" }

        static func covered(_ domain: String, by domains: some Sequence<String>) -> Bool {
            domains.contains { domain == $0 || domain.hasSuffix("." + $0) }
        }

        /// For plain network/cosmetic triggers. Mixed scopes are supported for body rules
        /// by applying the negative half as a per-batch mask.
        func apply(to trigger: inout Rule) {
            if !include.isEmpty {
                trigger["if-top-url"] = include.map(ContentRuleCompiler.hostPattern)
            } else if !exclude.isEmpty {
                trigger["unless-top-url"] = exclude.map(ContentRuleCompiler.hostPattern)
            }
        }

        var mask: [String] { include.isEmpty ? [] : exclude }
    }

    private enum GroupKind: Hashable {
        case network, importantNetwork, genericCosmetic, specificCosmetic
    }

    private struct Group: Hashable {
        var kind: GroupKind
        var mask: [String] = []
    }

    public static func compile(_ list: ParsedFilterList, disabledSites: [String] = [],
                               chunkSize: Int = defaultChunkSize) -> Output {
        compileResolved(network: list.effectiveNetwork, cosmetic: list.cosmetic,
                        disabledSites: disabledSites, chunkSize: chunkSize)
    }

    /// Callers preparing a matcher can share the deduplicated network rules.
    public static func compileResolved(network: [NetworkFilter], cosmetic: [CosmeticFilter],
                                       disabledSites: [String] = [], chunkSize: Int = defaultChunkSize) -> Output {
        var blocks: [Group: [Rule]] = [:]
        var groupOrder: [Group] = []

        func add(_ rule: Rule, to group: Group) {
            if blocks[group] == nil { groupOrder.append(group) }
            blocks[group, default: []].append(rule)
        }

        var requestExceptions: [Rule] = []
        var pageExceptions: [Rule] = []
        var elementExceptions: [Rule] = []
        var genericExceptions: [Rule] = []
        var specificExceptions: [Rule] = []
        for filter in network {
            if let page = filter.pageException {
                guard let rule = pageException(for: filter) else { continue }
                switch page {
                case .document: pageExceptions.append(rule)
                case .elementHiding: elementExceptions.append(rule)
                case .genericHiding: genericExceptions.append(rule)
                case .specificHiding: specificExceptions.append(rule)
                }
                continue
            }

            let scope = DomainScope(filter.includeDomains, filter.excludeDomains)
            guard !scope.nothingMatches else { continue }
            // WebKit has no AND operator for top URL conditions. Do not broaden
            // a mixed exception into an allowance for its explicitly excluded pages.
            if filter.isException && !scope.mask.isEmpty { continue }
            for regex in filter.urlRegexes {
                var trigger = requestTrigger(for: filter, regex: regex)
                scope.apply(to: &trigger)
                if filter.isException {
                    requestExceptions.append(rule(trigger, type: "ignore-previous-rules"))
                } else {
                    add(rule(trigger, type: "block"),
                        to: Group(kind: filter.isImportant ? .importantNetwork : .network, mask: scope.mask))
                }
            }
        }

        for (group, rule) in cosmeticRules(cosmetic) { add(rule, to: group) }

        let userExceptions: [Rule] = hostException(disabledSites).map { [$0] } ?? []
        let tailByKind: [GroupKind: [String]] = [
            .network: encoded(requestExceptions + pageExceptions + userExceptions),
            // Preserve the user's toggle and document compatibility allowlists, but uBO
            // $important rules override ordinary resource exceptions.
            .importantNetwork: encoded(pageExceptions + userExceptions),
            .genericCosmetic: encoded(pageExceptions + elementExceptions + genericExceptions + userExceptions),
            .specificCosmetic: encoded(pageExceptions + elementExceptions + specificExceptions + userExceptions),
        ]

        var batches: [Batch] = []
        var count = 0
        var counted = Set<String>()
        for group in groupOrder {
            let body = encoded(blocks[group] ?? [])
            var tail = tailByKind[group.kind] ?? []
            if let mask = hostException(group.mask) { tail += encoded([mask]) }
            // Do not shed exceptions to fit a chunk. Increasing the chunk to one body
            // rule plus exceptions is safe; WebKit still enforces its own absolute limit.
            let room = max(1, max(1, chunkSize) - tail.count)
            count += body.count
            count += tail.lazy.filter { counted.insert($0).inserted }.count
            var index = 0
            while index < body.count {
                let limit = index + min(room, body.count - index)
                batches.append(Batch(body: body[index..<limit], tail: tail))
                index = limit
            }
        }
        return Output(batches: batches, ruleCount: count)
    }

    private static func requestTrigger(for filter: NetworkFilter, regex: String) -> Rule {
        var trigger: Rule = ["url-filter": regex]
        if filter.isCaseSensitive { trigger["url-filter-is-case-sensitive"] = true }
        if let frame = filter.frameContext { trigger["load-context"] = [frame.rawValue] }
        if let thirdParty = filter.thirdParty {
            trigger["load-type"] = [thirdParty ? "third-party" : "first-party"]
        }
        if !filter.resourceTypes.isEmpty {
            trigger["resource-type"] = filter.resourceTypes.map(\.rawValue).sorted()
        }
        return trigger
    }

    private static func pageException(for filter: NetworkFilter) -> Rule? {
        // The parser accepts page URL OR a separable domain-only constraint.
        // Combining two independent nontrivial URL conditions is unsupported.
        var trigger: Rule = ["url-filter": ".*"]
        if filter.urlRegex == ".*" {
            let scope = DomainScope(filter.includeDomains, filter.excludeDomains)
            guard !scope.nothingMatches, scope.mask.isEmpty else { return nil }
            scope.apply(to: &trigger)
        } else {
            guard filter.includeDomains.isEmpty, filter.excludeDomains.isEmpty else { return nil }
            trigger["if-top-url"] = filter.urlRegexes
            if filter.isCaseSensitive { trigger["top-url-filter-is-case-sensitive"] = true }
        }
        return rule(trigger, type: "ignore-previous-rules")
    }

    private static func rule(_ trigger: Rule, type: String, selector: String? = nil) -> Rule {
        var action = ["type": type]
        if let selector { action["selector"] = selector }
        return ["trigger": trigger, "action": action]
    }

    private static func hostException(_ domains: [String]) -> Rule? {
        let domains = Set(domains.map { $0.lowercased() }.filter {
            !$0.isEmpty && $0.utf8.allSatisfy(FilterParser.isHostByte)
        }).sorted()
        guard !domains.isEmpty else { return nil }
        return rule(["url-filter": ".*", "if-top-url": domains.map(hostPattern)], type: "ignore-previous-rules")
    }

    /// A host-boundary test on the canonical URL (not a suffix test on arbitrary text).
    static func hostPattern(_ host: String) -> String {
        // Userinfo may contain encoded punctuation, including dots and colons. It cannot
        // contain a raw @. Subdomains must be separated by a literal dot.
        "^[a-z][a-z0-9.+-]*://([^/?#@]*@)?([a-z0-9_.%-]+\\.)?" +
            host.replacingOccurrences(of: ".", with: "\\.") + "[:/?#]"
    }

    /// Keep unrelated selector exceptions away from network rules and handle nested
    /// exceptions without ignoring any other selector's batch.
    private static func cosmeticRules(_ filters: [CosmeticFilter]) -> [(Group, Rule)] {
        var exceptions: [String: [DomainScope]] = [:]
        for filter in filters where filter.isException {
            let scope = DomainScope(filter.includeDomains, filter.excludeDomains)
            if !scope.nothingMatches { exceptions[filter.selector, default: []].append(scope) }
        }

        struct Key: Hashable {
            var scope: DomainScope
            var generic: Bool
        }

        var groups: [Key: [String]] = [:]
        var order: [Key] = []
        for filter in filters where !filter.isException {
            var excluded = Set(filter.excludeDomains)
            var include = filter.includeDomains
            var cancelled = false
            for exception in exceptions[filter.selector] ?? [] {
                if exception.include.isEmpty {
                    // A global exception cancels a selector. If it explicitly excludes
                    // sites, those are the only places where hiding may still apply.
                    guard !exception.exclude.isEmpty else { cancelled = true; break }
                    if include.isEmpty {
                        include = exception.exclude
                    } else {
                        let current = include
                        include = current.filter { DomainScope.covered($0, by: exception.exclude) }
                        include += exception.exclude.filter { DomainScope.covered($0, by: current) }
                        if include.isEmpty { cancelled = true; break }
                    }
                } else {
                    // Nested re-inclusion under an exception cannot be combined with
                    // another nontrivial condition. Preserve page content in that corner.
                    excluded.formUnion(exception.include)
                }
            }
            guard !cancelled else { continue }
            let scope = DomainScope(include, Array(excluded))
            if scope.nothingMatches { continue }
            let key = Key(scope: scope, generic: filter.includeDomains.isEmpty)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(filter.selector)
        }

        var rules: [(Group, Rule)] = []
        for key in order {
            guard let groupSelectors = groups[key] else { continue }
            var unique = Set<String>()
            let selectors = groupSelectors.filter { unique.insert($0).inserted }
            var trigger: Rule = ["url-filter": ".*"]
            key.scope.apply(to: &trigger)
            let group = Group(kind: key.generic ? .genericCosmetic : .specificCosmetic, mask: key.scope.mask)
            for start in stride(from: 0, to: selectors.count, by: selectorsPerRule) {
                let batch = selectors[start..<min(start + selectorsPerRule, selectors.count)]
                rules.append((group, rule(trigger, type: "css-display-none", selector: ":is(" + batch.joined(separator: ", ") + ")")))
            }
        }
        return rules
    }

    /// Encode each rule once. Splitting a batch keeps it paired with the exact same tail.
    private static func encoded(_ rules: [Rule]) -> [String] {
        var seen = Set<String>()
        return rules.compactMap { rule in
            var bytes: [UInt8] = []
            bytes.reserveCapacity(128)
            guard writeJSON(rule, to: &bytes) else { return nil }
            let string = String(decoding: bytes, as: UTF8.self)
            return seen.insert(string).inserted ? string : nil
        }
    }

    private static func writeJSON(_ value: Any, to out: inout [UInt8]) -> Bool {
        switch value {
        case let boolean as Bool:
            out.append(contentsOf: boolean ? "true".utf8 : "false".utf8)
        case let string as String:
            writeJSONString(string, to: &out)
        case let strings as [String]:
            out.append(UInt8(ascii: "["))
            for (index, string) in strings.enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                writeJSONString(string, to: &out)
            }
            out.append(UInt8(ascii: "]"))
        case let object as [String: Any]:
            out.append(UInt8(ascii: "{"))
            for (index, key) in object.keys.sorted().enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                writeJSONString(key, to: &out)
                out.append(UInt8(ascii: ":"))
                guard writeJSON(object[key]!, to: &out) else { return false }
            }
            out.append(UInt8(ascii: "}"))
        case let array as [Any]:
            out.append(UInt8(ascii: "["))
            for (index, element) in array.enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                guard writeJSON(element, to: &out) else { return false }
            }
            out.append(UInt8(ascii: "]"))
        default:
            return false
        }
        return true
    }

    private static let hexDigits = Array("0123456789abcdef".utf8)

    private static func writeJSONString(_ string: String, to out: inout [UInt8]) {
        out.append(UInt8(ascii: "\""))
        for byte in string.utf8 {
            switch byte {
            case UInt8(ascii: "\""): out.append(UInt8(ascii: "\\")); out.append(byte)
            case UInt8(ascii: "\\"): out.append(UInt8(ascii: "\\")); out.append(byte)
            case 0x0A: out.append(UInt8(ascii: "\\")); out.append(UInt8(ascii: "n"))
            case 0x0D: out.append(UInt8(ascii: "\\")); out.append(UInt8(ascii: "r"))
            case 0x09: out.append(UInt8(ascii: "\\")); out.append(UInt8(ascii: "t"))
            case 0..<0x20:
                out.append(contentsOf: Array("\\u00".utf8))
                out.append(hexDigits[Int(byte >> 4)])
                out.append(hexDigits[Int(byte & 0xF)])
            default:
                out.append(byte)
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}
