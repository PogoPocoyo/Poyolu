import Foundation

/// Turns parsed filters into WebKit content-rule-list JSON.
///
/// WebKit applies rules in order and `ignore-previous-rules` only affects
/// rules before it in the same list, so every chunk is laid out as:
/// blocking rules → element hiding → exceptions → page allowlists.
public enum ContentRuleCompiler {
    public static let defaultChunkSize = 40_000
    static let selectorsPerRule = 250

    public struct Output: Sendable {
        /// One JSON array per WebKit rule list.
        public var chunks: [String]
        public var ruleCount: Int
    }

    /// - Parameters:
    ///   - disabledSites: sites where the user turned blocking off.
    public static func compile(_ list: ParsedFilterList, disabledSites: [String] = [],
                               chunkSize: Int = defaultChunkSize) -> Output {
        var blocking: [[String: Any]] = []
        var exceptions: [[String: Any]] = []
        var allowlists: [[String: Any]] = []

        for filter in list.network {
            if filter.isPageAllowlist {
                allowlists.append(pageAllowlist(filter.includeDomains))
                continue
            }
            let rule = ["trigger": trigger(for: filter),
                        "action": ["type": filter.isException ? "ignore-previous-rules" : "block"]]
            if filter.isException { exceptions.append(rule) } else { blocking.append(rule) }
        }

        let cosmetic = cosmeticRules(list.cosmetic)
        if !disabledSites.isEmpty {
            allowlists.append(pageAllowlist(disabledSites))
        }

        let tail = exceptions + allowlists
        let body = blocking + cosmetic
        let room = max(1, chunkSize - tail.count)
        var chunks: [String] = []
        var index = 0
        repeat {
            let slice = Array(body[index..<min(index + room, body.count)])
            index += room
            chunks.append(json(slice + tail))
        } while index < body.count
        return Output(chunks: chunks, ruleCount: body.count + tail.count)
    }

    static func trigger(for filter: NetworkFilter) -> [String: Any] {
        var trigger: [String: Any] = ["url-filter": filter.urlRegex]
        if let thirdParty = filter.thirdParty {
            trigger["load-type"] = [thirdParty ? "third-party" : "first-party"]
        }
        if !filter.resourceTypes.isEmpty {
            trigger["resource-type"] = filter.resourceTypes.map(\.rawValue).sorted()
        }
        // WebKit doesn't allow if-domain and unless-domain together.
        if !filter.includeDomains.isEmpty {
            trigger["if-domain"] = filter.includeDomains.map { "*" + $0 }
        } else if !filter.excludeDomains.isEmpty {
            trigger["unless-domain"] = filter.excludeDomains.map { "*" + $0 }
        }
        return trigger
    }

    static func pageAllowlist(_ domains: [String]) -> [String: Any] {
        ["trigger": ["url-filter": ".*", "if-domain": domains.map { "*" + $0 }],
         "action": ["type": "ignore-previous-rules"]]
    }

    /// Groups selectors into as few css-display-none rules as possible.
    static func cosmeticRules(_ filters: [CosmeticFilter]) -> [[String: Any]] {
        // Generic exceptions ("example.com#@#.ad") exclude a selector on those sites.
        var genericExceptions: [String: Set<String>] = [:]
        for filter in filters where filter.isException {
            for domain in filter.includeDomains {
                genericExceptions[filter.selector, default: []].insert(domain)
            }
        }

        struct Key: Hashable {
            var include: [String]
            var exclude: [String]
        }
        var groups: [Key: [String]] = [:]
        var order: [Key] = []
        for filter in filters where !filter.isException {
            let key: Key
            if !filter.includeDomains.isEmpty {
                let excluded = genericExceptions[filter.selector] ?? []
                let include = filter.includeDomains.filter { !excluded.contains($0) }.sorted()
                if include.isEmpty { continue }
                key = Key(include: include, exclude: [])
            } else {
                let exclude = Set(filter.excludeDomains).union(genericExceptions[filter.selector] ?? [])
                key = Key(include: [], exclude: exclude.sorted())
            }
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(filter.selector)
        }

        var rules: [[String: Any]] = []
        for key in order {
            var unique = Set<String>()
            let selectors = (groups[key] ?? []).filter { unique.insert($0).inserted }
            var start = 0
            while start < selectors.count {
                let batch = selectors[start..<min(start + selectorsPerRule, selectors.count)]
                start += selectorsPerRule
                var trigger: [String: Any] = ["url-filter": ".*"]
                if !key.include.isEmpty {
                    trigger["if-domain"] = key.include.map { "*" + $0 }
                } else if !key.exclude.isEmpty {
                    trigger["unless-domain"] = key.exclude.map { "*" + $0 }
                }
                rules.append(["trigger": trigger,
                              "action": ["type": "css-display-none", "selector": batch.joined(separator: ", ")]])
            }
        }
        return rules
    }

    /// The rules as a JSON array, keys sorted. Written directly: the rules
    /// only hold strings, string arrays and objects, and this is about ten
    /// times faster than JSONSerialization for ~125,000 rules.
    static func json(_ rules: [[String: Any]]) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(rules.count * 140)
        out.append(UInt8(ascii: "["))
        for (index, rule) in rules.enumerated() {
            if index > 0 { out.append(UInt8(ascii: ",")) }
            guard writeJSON(rule, to: &out) else { return "[]" }
        }
        out.append(UInt8(ascii: "]"))
        return String(decoding: out, as: UTF8.self)
    }

    private static func writeJSON(_ value: Any, to out: inout [UInt8]) -> Bool {
        switch value {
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
