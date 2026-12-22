import Foundation

/// A filter list Poyolu can download and apply.
public struct FilterListInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let summary: String
    public let url: URL

    public init(id: String, name: String, summary: String, url: URL) {
        self.id = id
        self.name = name
        self.summary = summary
        self.url = url
    }
}

/// The lists offered in Settings. They're fetched from their publishers at
/// update time; none are bundled with the app.
public enum FilterListCatalog {
    public static let all: [FilterListInfo] = [
        FilterListInfo(id: "easylist", name: "EasyList", summary: "Ads",
                       url: URL(string: "https://easylist.to/easylist/easylist.txt")!),
        FilterListInfo(id: "easyprivacy", name: "EasyPrivacy", summary: "Trackers",
                       url: URL(string: "https://easylist.to/easylist/easyprivacy.txt")!),
        FilterListInfo(id: "easylist-cookie", name: "EasyList Cookie List", summary: "Cookie banners",
                       url: URL(string: "https://secure.fanboy.co.nz/fanboy-cookiemonster.txt")!),
        FilterListInfo(id: "ubo-filters", name: "uBlock filters", summary: "Ads, popups and scriptlets",
                       url: URL(string: "https://ublockorigin.github.io/uAssets/filters/filters.txt")!),
        FilterListInfo(id: "ubo-privacy", name: "uBlock filters – Privacy", summary: "Trackers",
                       url: URL(string: "https://ublockorigin.github.io/uAssets/filters/privacy.txt")!),
        FilterListInfo(id: "peter-lowe", name: "Peter Lowe's Ad and tracking server list", summary: "Ad and tracking servers",
                       url: URL(string: "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=0&mimetype=plaintext")!),
        FilterListInfo(id: "ubo-badware", name: "uBlock Badware", summary: "Malicious sites and redirects",
                       url: URL(string: "https://ublockorigin.github.io/uAssets/filters/badware.txt")!),
        FilterListInfo(id: "ubo-quick", name: "uBlock Quick Fixes", summary: "Site fixes and anti-adblock rules",
                       url: URL(string: "https://ublockorigin.github.io/uAssets/filters/quick-fixes.txt")!),
        adguard("ag-base", 2, "Base", "Ad blocking beyond EasyList", suffix: "_without_easylist"),
        adguard("ag-mobile", 11, "Mobile Ads", "Mobile ad networks"),
        adguard("ag-tracking", 3, "Tracking Protection", "Extra tracking protection"),
        adguard("ag-popups", 19, "Popups", "Overlay and popup annoyances"),
        adguard("ag-cookies", 18, "Cookie Notices", "Consent notices"),
        adguard("ag-social", 4, "Social Media", "Social widgets"),
        adguard("ag-annoyances", 21, "Other Annoyances", "Additional site interruptions"),
    ]

    private static func adguard(_ id: String, _ number: Int, _ title: String, _ summary: String,
                                suffix: String = "") -> FilterListInfo {
        FilterListInfo(id: id, name: "AdGuard " + title, summary: summary,
                       url: URL(string: "https://filters.adtidy.org/extension/ublock/filters/\(number)\(suffix).txt")!)
    }

    public static let defaultEnabledIDs = ["easylist", "easyprivacy", "ubo-filters", "ubo-badware",
        "ubo-quick", "ag-base", "ag-mobile", "ag-popups", "ag-cookies"]
    static let previousAdvanced = ["easylist", "easyprivacy", "easylist-cookie", "ubo-filters",
        "peter-lowe", "ubo-badware", "ubo-quick", "ag-base", "ag-mobile", "ag-popups"]
    public static let legacyIDs = ["easylist", "easyprivacy", "easylist-cookie", "ubo-filters", "peter-lowe"]

    public static func info(_ id: String) -> FilterListInfo? { all.first { $0.id == id } }

    /// A small starter list used until the real lists have been downloaded.
    public static let starterRules = """
    ! Poyolu starter rules: a few well-known ad and analytics hosts.
    ||doubleclick.net^
    ||googlesyndication.com^
    ||googleadservices.com^
    ||google-analytics.com^
    ||googletagmanager.com^
    ||adservice.google.com^
    ||amazon-adsystem.com^
    ||adnxs.com^
    ||criteo.com^
    ||criteo.net^
    ||taboola.com^
    ||outbrain.com^
    ||scorecardresearch.com^
    ||quantserve.com^
    ||hotjar.com^
    ||moatads.com^
    ||rubiconproject.com^
    ||pubmatic.com^
    ||openx.net^
    ||casalemedia.com^
    ||adsrvr.org^
    ||bidswitch.net^
    ||smartadserver.com^
    ||yieldmo.com^
    ||sharethrough.com^
    ||3lift.com^
    ||connect.facebook.net/*/fbevents.js
    ||analytics.tiktok.com^
    ||bat.bing.com^
    ||static.ads-twitter.com^
    """
}

/// Resource types understood by WebKit content blockers.
public enum FilterResourceType: String, Codable, CaseIterable, Sendable {
    case document
    case image
    case styleSheet = "style-sheet"
    case script
    case font
    case raw
    case media
    case popup
    case ping
    case websocket
}

public enum PageException: String, Codable, Sendable {
    case document
    case elementHiding
    case genericHiding
    case specificHiding
}

public enum FilterFrameContext: String, Codable, Sendable {
    case topFrame = "top-frame"
    case childFrame = "child-frame"
}

public struct NetworkFilter: Codable, Equatable, Sendable {
    public var raw: String
    /// WebKit-compatible regular expression for the URL.
    public var urlRegex: String
    /// ABP's trailing ^ also matches the end of the URL. WebKit's restricted
    /// regular expressions need a second rule rather than an alternation.
    var endURLRegex: String?
    public var urlRegexes: [String] { endURLRegex.map { [urlRegex, $0] } ?? [urlRegex] }
    public var isException: Bool
    /// nil = any party; true = third-party only; false = first-party only.
    public var thirdParty: Bool?
    /// Empty = all types.
    public var resourceTypes: Set<FilterResourceType>
    public var includeDomains: [String]
    public var excludeDomains: [String]
    /// Page-wide exceptions match the top URL, not every request or the entire host.
    public var pageException: PageException?
    public var isPageAllowlist: Bool { pageException == .document }
    public var isImportant = false
    public var isCaseSensitive = false
    public var frameContext: FilterFrameContext?
    /// Semantic key includes all supported options and can be cancelled by $badfilter.
    var canonicalKey: String = ""
    /// Host from a "||host" anchor, used to index rules.
    public var anchorHost: String?
    /// A literal piece of the pattern every matching URL contains (lowercased).
    public var token: String?
}

public struct CosmeticFilter: Equatable, Sendable {
    public var selector: String
    public var includeDomains: [String]
    public var excludeDomains: [String]
    public var isException: Bool
}

public struct ScriptletFilter: Codable, Equatable, Sendable {
    public var name: String
    public var args: [String]
    public var includeDomains: [String]
    public var excludeDomains: [String]
    public var isException: Bool
}

public struct ParsedFilterList: Equatable, Sendable {
    public var title: String?
    public var network: [NetworkFilter] = []
    public var cosmetic: [CosmeticFilter] = []
    public var scriptlets: [ScriptletFilter] = []
    /// Lines that are valid filters but use syntax Poyolu can't apply on iOS.
    public var unsupported = 0
    var disabledNetworkKeys: Set<String> = []

    public init() {}

    /// Resolve cancellations across all enabled subscriptions before handing rules to WebKit.
    public var effectiveNetwork: [NetworkFilter] {
        var seen = Set<String>()
        return network.filter { rule in
            rule.canonicalKey.isEmpty
                || (!disabledNetworkKeys.contains(rule.canonicalKey) && seen.insert(rule.canonicalKey).inserted)
        }
    }

    public mutating func append(_ other: ParsedFilterList) {
        network += other.network
        cosmetic += other.cosmetic
        scriptlets += other.scriptlets
        disabledNetworkKeys.formUnion(other.disabledNetworkKeys)
        unsupported += other.unsupported
    }
}

/// Parses Adblock Plus / uBlock Origin style filter lists into the subset
/// that iOS can apply: network rules, element hiding and a set of scriptlets.
///
/// Lists add up to ~150,000 lines, so the parser works on UTF-8 bytes
/// rather than Characters: filter syntax is ASCII, and the few lines with
/// other text take the general path. That's several times faster than
/// Character and Foundation string searches, which matters because the
/// lists are parsed again whenever they update.
public enum FilterParser {
    public static func parse(_ text: String) -> ParsedFilterList {
        var result = ParsedFilterList()
        var conditions: [Bool?] = []
        var active = true
        forEachLine(of: text) { rawLine in
            // Normalise the UTF-8 BOM sometimes used on the first list line.
            let line = trimmedWhitespace(rawLine.hasPrefix("\u{FEFF}") ? String(rawLine.dropFirst()) : rawLine)
            if line.hasPrefix("!#if ") {
                conditions.append(condition(String(line.dropFirst(5))))
                active = conditions.allSatisfy { $0 == true }
                return
            }
            if line == "!#else" {
                if let last = conditions.indices.last { conditions[last] = conditions[last].map { !$0 } }
                active = conditions.allSatisfy { $0 == true }
                return
            }
            if line == "!#endif" {
                if !conditions.isEmpty { conditions.removeLast() }
                active = conditions.allSatisfy { $0 == true }
                return
            }
            guard active else { return }
            let bytes = Array(line.utf8)
            guard let first = bytes.first, first != UInt8(ascii: "[") else { return }
            if first == UInt8(ascii: "!") {
                if result.title == nil, line.lowercased().hasPrefix("! title:") {
                    result.title = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                }
                return
            }
            // "#" alone starts a comment in hosts-style lists; "##"/"#@#" are cosmetic.
            if first == UInt8(ascii: "#"), !bytes.hasPrefix("##"), !bytes.hasPrefix("#@#") { return }
            parseLine(line, bytes: bytes, into: &result)
        }
        return result
    }

    static func parseLine(_ line: String, into result: inout ParsedFilterList) {
        parseLine(line, bytes: Array(line.utf8), into: &result)
    }

    static func parseLine(_ line: String, bytes: [UInt8], into result: inout ParsedFilterList) {
        if let range = bytes.firstRange(of: "#@#+js(") ?? bytes.firstRange(of: "##+js(") {
            if let scriptlet = parseScriptlet(line, markerRange: line.utf8Range(range)) {
                result.scriptlets.append(scriptlet)
            } else {
                result.unsupported += 1
            }
            return
        }
        if bytes.contains(35) {
            if let range = bytes.firstRange(of: "#%#//scriptlet(") ?? bytes.firstRange(of: "#@%#//scriptlet(") {
                if let entry = adguardScriptlet(line, marker: line.utf8Range(range)) {
                    result.scriptlets.append(entry)
                } else { result.unsupported += 1 }
                return
            }
            if let range = bytes.firstRange(of: "#?#") ?? bytes.firstRange(of: "#@?#") {
                let marker = line.utf8Range(range)
                if let entry = proceduralRule(line, marker: marker) {
                    result.scriptlets.append(entry)
                } else if let rule = parseCosmetic(line, markerRange: marker) {
                    result.cosmetic.append(rule)
                } else { result.unsupported += 1 }
                return
            }
        }
        for marker in unsupportedMarkers where bytes.firstRange(of: marker) != nil {
            result.unsupported += 1
            return
        }
        if let range = bytes.firstRange(of: "#@#") ?? bytes.firstRange(of: "##") {
            if let cosmetic = parseCosmetic(line, markerRange: line.utf8Range(range)) {
                result.cosmetic.append(cosmetic)
            } else if let rule = proceduralRule(line, marker: line.utf8Range(range)) {
                result.scriptlets.append(rule)
            } else {
                result.unsupported += 1
            }
            return
        }
        if let (network, disabled) = parseNetworkEntry(line, bytes: bytes) {
            if disabled { result.disabledNetworkKeys.insert(network.canonicalKey) }
            else { result.network.append(network) }
        } else {
            result.unsupported += 1
        }
    }

    /// Minimum explicitly known capabilities; skip both sides of unfamiliar expressions.
    /// In particular, WKWebView is not the legacy Safari uBlock extension.
    static func condition(_ expression: String) -> Bool? {
        let tokens = expression.replacingOccurrences(of: "(", with: " ( ")
            .replacingOccurrences(of: ")", with: " ) ")
            .replacingOccurrences(of: "!", with: " ! ")
            .replacingOccurrences(of: "&&", with: " && ")
            .replacingOccurrences(of: "||", with: " || ")
            .split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty, tokens.count <= 64 else { return nil }
        var index = 0
        func take(_ token: Substring) -> Bool {
            guard index < tokens.count, tokens[index] == token else { return false }
            index += 1
            return true
        }
        func operand() -> Bool? {
            if take("!") { return operand().map { !$0 } }
            if take("(") {
                let result = disjunction()
                return take(")") ? result : nil
            }
            guard index < tokens.count else { return nil }
            let token = tokens[index]
            index += 1
            switch token {
            case "true", "env_mobile": return true
            case "false", "env_chromium", "env_firefox", "env_edge", "env_safari", "env_mv3",
                 "ext_ublock", "ext_ubol", "ext_abp", "ext_devbuild", "adguard",
                 "adguard_app_android", "adguard_app_ios", "adguard_app_mac", "adguard_app_windows",
                 "adguard_ext_android_cb", "adguard_ext_chromium", "adguard_ext_edge",
                 "adguard_ext_firefox", "adguard_ext_opera", "adguard_ext_safari",
                 "cap_html_filtering", "cap_user_stylesheet": return false
            default: return nil
            }
        }
        func conjunction() -> Bool? {
            var result = operand()
            while take("&&") {
                let next = operand()
                if let left = result, let right = next { result = left && right }
                else { result = nil }
            }
            return result
        }
        func disjunction() -> Bool? {
            var result = conjunction()
            while take("||") {
                let next = conjunction()
                if let left = result, let right = next { result = left || right }
                else { result = nil }
            }
            return result
        }
        let result = disjunction()
        return index == tokens.count ? result : nil
    }

    static let unsupportedMarkers: [[UInt8]] = ["#?#", "#@?#", "#$#", "#@$#", "#%#", "#@%#", "$$", "$@$", "##^", "#@#^"]
        .map { Array($0.utf8) }

    // MARK: Lines and whitespace

    /// Calls `body` with each line, split where NSString's line enumeration
    /// splits: \n, \r, \r\n, U+0085, U+2028 and U+2029.
    static func forEachLine(of text: String, _ body: (String) -> Void) {
        var text = text
        text.makeContiguousUTF8()
        text.utf8.withContiguousStorageIfAvailable { buffer in
            let count = buffer.count
            var start = 0
            var index = 0
            while index < count {
                let byte = buffer[index]
                var breakLength = 0
                switch byte {
                case 0x0A: breakLength = 1
                case 0x0D: breakLength = index + 1 < count && buffer[index + 1] == 0x0A ? 2 : 1
                case 0xC2: if index + 1 < count, buffer[index + 1] == 0x85 { breakLength = 2 }
                case 0xE2:
                    if index + 2 < count, buffer[index + 1] == 0x80, buffer[index + 2] == 0xA8 || buffer[index + 2] == 0xA9 {
                        breakLength = 3
                    }
                default: break
                }
                if breakLength > 0 {
                    if index > start { body(String(decoding: UnsafeBufferPointer(rebasing: buffer[start..<index]), as: UTF8.self)) }
                    index += breakLength
                    start = index
                } else {
                    index += 1
                }
            }
            if count > start { body(String(decoding: UnsafeBufferPointer(rebasing: buffer[start..<count]), as: UTF8.self)) }
        }
    }

    /// `trimmingCharacters(in: .whitespaces)`, without Foundation for the
    /// usual case of ASCII ends.
    static func trimmedWhitespace(_ text: String) -> String {
        trimmedWhitespace(text[...])
    }

    static func trimmedWhitespace(_ text: Substring) -> String {
        let utf8 = text.utf8
        guard let first = utf8.first, let last = utf8.last else { return "" }
        if first < 0x80, last < 0x80 {
            var start = utf8.startIndex
            var end = utf8.endIndex
            while start < end, utf8[start] == 0x20 || utf8[start] == 0x09 { start = utf8.index(after: start) }
            while end > start {
                let before = utf8.index(before: end)
                guard utf8[before] == 0x20 || utf8[before] == 0x09 else { break }
                end = before
            }
            // A non-ASCII byte now at either end could be other whitespace.
            if start == end { return "" }
            if utf8[start] < 0x80, utf8[utf8.index(before: end)] < 0x80 {
                if start == utf8.startIndex && end == utf8.endIndex { return String(text) }
                return String(decoding: Array(utf8[start..<end]), as: UTF8.self)
            }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Domains

    static func splitDomains(_ text: Substring, separator: Character) -> (include: [String], exclude: [String])? {
        let bytes = Array(text.utf8)
        guard let separatorByte = separator.asciiValue, bytes.allSatisfy({ $0 < 0x80 }) else {
            return splitDomainsSlowly(text, separator: separator)
        }
        var include: [String] = []
        var exclude: [String] = []
        for part in bytes.split(separator: separatorByte) {
            var start = part.startIndex
            var end = part.endIndex
            while start < end, part[start] == 0x20 || part[start] == 0x09 { start += 1 }
            while end > start, part[end - 1] == 0x20 || part[end - 1] == 0x09 { end -= 1 }
            let negated = start < end && part[start] == UInt8(ascii: "~")
            if negated { start += 1 }
            // Entity ("google.*") and regex domains can't be expressed in WebKit.
            guard start < end else { return nil }
            var domain = [UInt8]()
            domain.reserveCapacity(end - start)
            for byte in part[start..<end] {
                let lower = asciiLowercased(byte)
                guard isHostByte(lower) else { return nil }
                domain.append(lower)
            }
            let string = String(decoding: domain, as: UTF8.self)
            if negated { exclude.append(string) } else { include.append(string) }
        }
        return (include, exclude)
    }

    /// The general path, for domain lists with non-ASCII text.
    static func splitDomainsSlowly(_ text: Substring, separator: Character) -> (include: [String], exclude: [String])? {
        var include: [String] = []
        var exclude: [String] = []
        for part in text.split(separator: separator) {
            var domain = part.trimmingCharacters(in: .whitespaces).lowercased()
            let negated = domain.hasPrefix("~")
            if negated { domain.removeFirst() }
            guard !domain.isEmpty, !domain.contains("*"), !domain.hasPrefix("/"),
                  domain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
            else { return nil }
            if negated { exclude.append(domain) } else { include.append(domain) }
        }
        return (include, exclude)
    }

    @inline(__always)
    static func asciiLowercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    /// a-z, 0-9, "." and "-" (lowercase letters only).
    @inline(__always)
    static func isHostByte(_ byte: UInt8) -> Bool {
        (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x30 && byte <= 0x39) || byte == 0x2E || byte == 0x2D
    }

    @inline(__always)
    static func isAlphanumeric(_ byte: UInt8) -> Bool {
        (byte >= 0x61 && byte <= 0x7A) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x30 && byte <= 0x39)
    }

    // MARK: Cosmetic

    static let unsupportedSelectorParts = [
        ":has-text(", ":-abp-", ":upward(", ":xpath(", ":matches-css", ":matches-path(", ":matches-attr(",
        ":matches-media(", ":matches-prop(", ":min-text-length(", ":others(", ":watch-attr(", ":remove(",
        ":remove-attr(", ":remove-class(", ":style(", ":spath(", ":if(", ":if-not(", ":nth-ancestor(",
        ":contains(", ":shadow-root",
    ]
    static let unsupportedSelectorBytes: [[UInt8]] = unsupportedSelectorParts.map { Array($0.utf8) }

    static func parseCosmetic(_ line: String, markerRange: Range<String.Index>) -> CosmeticFilter? {
        let isException = line[markerRange].hasPrefix("#@")
        let selector = trimmedWhitespace(line[markerRange.upperBound...])
        guard isPlausibleSelector(selector),
              let domains = splitDomains(line[..<markerRange.lowerBound], separator: ",")
        else { return nil }
        return CosmeticFilter(selector: selector, includeDomains: domains.include,
                              excludeDomains: domains.exclude, isException: isException)
    }

    /// Rejects selectors that WebKit's content-blocker compiler could choke on.
    static func isPlausibleSelector(_ selector: String) -> Bool {
        let bytes = Array(selector.utf8)
        guard !bytes.isEmpty, bytes.count <= 1000, bytes.allSatisfy({ $0 < 0x80 }) else { return false }
        if bytes.contains(UInt8(ascii: "{")) || bytes.contains(UInt8(ascii: "}")) || bytes.hasPrefix("+js") { return false }
        // Every unsupported part starts with ":".
        var index = 0
        while let colon = bytes[index...].firstIndex(of: UInt8(ascii: ":")) {
            for part in unsupportedSelectorBytes where colon + part.count <= bytes.count {
                var matches = true
                for offset in 1..<part.count where asciiLowercased(bytes[colon + offset]) != part[offset] {
                    matches = false
                    break
                }
                if matches { return false }
            }
            index = colon + 1
        }
        var parens = 0, brackets = 0
        var quote: UInt8?
        for byte in bytes {
            if let open = quote {
                if byte == open { quote = nil }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""), UInt8(ascii: "'"): quote = byte
            case UInt8(ascii: "("): parens += 1
            case UInt8(ascii: ")"): parens -= 1
            case UInt8(ascii: "["): brackets += 1
            case UInt8(ascii: "]"): brackets -= 1
            default: break
            }
            if parens < 0 || brackets < 0 { return false }
        }
        return parens == 0 && brackets == 0 && quote == nil
    }

    // MARK: Scriptlets

    static func parseScriptlet(_ line: String, markerRange: Range<String.Index>) -> ScriptletFilter? {
        let isException = line[markerRange].hasPrefix("#@#")
        guard line.hasSuffix(")"),
              let domains = splitDomains(line[..<markerRange.lowerBound], separator: ",")
        else { return nil }
        let inner = line[markerRange.upperBound..<line.index(before: line.endIndex)]
        var parts = splitScriptletArguments(String(inner))
        if parts.isEmpty {
            guard isException else { return nil }
            return ScriptletFilter(name: "", args: [], includeDomains: domains.include,
                                   excludeDomains: domains.exclude, isException: true)
        }
        var name = parts.removeFirst()
        if name.hasSuffix(".js") { name.removeLast(3) }
        let canonical = ScriptletLibrary.canonicalName(name)
        // Exceptions may name any scriptlet; filters only the ones Poyolu implements.
        guard isException || canonical != nil else { return nil }
        if !isException && domains.include.isEmpty { return nil } // generic scriptlets are too broad
        return ScriptletFilter(name: canonical ?? name, args: parts, includeDomains: domains.include,
                               excludeDomains: domains.exclude, isException: isException)
    }

    static func splitScriptletArguments(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var previousWasBackslash = false
        for character in text {
            if character == "," && previousWasBackslash {
                // "\," is an escaped comma inside an argument.
                current.removeLast()
                current.append(character)
            } else if character == "," {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
            previousWasBackslash = character == "\\" && !previousWasBackslash
        }
        parts.append(current.trimmingCharacters(in: .whitespaces))
        if parts.count == 1, parts[0].isEmpty { return [] }
        return parts.map { part in
            if part.count >= 2, let first = part.first, (first == "'" || first == "\""), part.last == first {
                return String(part.dropFirst().dropLast())
            }
            return part
        }
    }

    // MARK: Network

    static let typeOptions: [String: FilterResourceType] = [
        "script": .script, "image": .image, "stylesheet": .styleSheet, "css": .styleSheet,
        "font": .font, "media": .media, "xmlhttprequest": .raw, "xhr": .raw,
        "subdocument": .document, "frame": .document, "popup": .popup,
        "ping": .ping, "websocket": .websocket, "other": .raw, "beacon": .ping,
    ]
    static let ignoredOptions: Set<String> = ["_", "__"]

    static func parseNetwork(_ rawLine: String) -> NetworkFilter? {
        guard let (filter, disabled) = parseNetworkEntry(rawLine, bytes: Array(rawLine.utf8)), !disabled else { return nil }
        return filter
    }

    static func parseNetworkEntry(_ rawLine: String, bytes rawBytes: [UInt8]) -> (NetworkFilter, Bool)? {
        let isException = rawBytes.hasPrefix("@@")
        let bytes = isException ? Array(rawBytes.dropFirst(2)) : rawBytes
        var patternBytes = bytes[...]
        var optionsText = ""
        // The first unescaped dollar is the option marker; don't accidentally
        // treat an unsupported option value (e.g. a URL or regex) as a literal URL.
        var escape = false
        for (index, byte) in bytes.enumerated() {
            if byte == UInt8(ascii: "$"), !escape {
                let remainder = bytes[(index + 1)...]
                guard !remainder.isEmpty, remainder.allSatisfy(isOptionByte) else { return nil }
                patternBytes = bytes[..<index]
                optionsText = String(decoding: remainder, as: UTF8.self)
                break
            }
            escape = byte == UInt8(ascii: "\\") && !escape
        }
        guard !patternBytes.isEmpty else { return nil }

        var filter = NetworkFilter(raw: rawLine, urlRegex: "", isException: isException, thirdParty: nil,
                                   resourceTypes: [], includeDomains: [], excludeDomains: [],
                                   pageException: nil, anchorHost: nil, token: nil)
        var negatedTypes: Set<FilterResourceType> = []
        var disabled = false
        var all = false
        var scopes = false

        if !optionsText.isEmpty {
            for rawOption in optionsText.split(separator: ",", omittingEmptySubsequences: false) {
                let option = String(rawOption).lowercased()
                switch option {
                case "third-party", "3p", "~first-party", "~1p":
                    guard filter.thirdParty != false else { return nil }
                    filter.thirdParty = true
                case "~third-party", "~3p", "first-party", "1p":
                    guard filter.thirdParty != true else { return nil }
                    filter.thirdParty = false
                case "document", "doc":
                    if isException {
                        guard filter.pageException == nil else { return nil }
                        filter.pageException = .document
                    } else {
                        guard filter.frameContext != .childFrame else { return nil }
                        filter.resourceTypes.insert(.document)
                        filter.frameContext = .topFrame
                    }
                case "elemhide", "ehide", "generichide", "ghide", "specifichide", "shide":
                    guard isException, filter.pageException == nil else { return nil }
                    if option == "elemhide" || option == "ehide" { filter.pageException = .elementHiding }
                    else if option == "generichide" || option == "ghide" { filter.pageException = .genericHiding }
                    else { filter.pageException = .specificHiding }
                case "subdocument", "frame":
                    guard filter.frameContext != .topFrame else { return nil }
                    filter.resourceTypes.insert(.document)
                    filter.frameContext = .childFrame
                case "important":
                    guard !isException else { return nil }
                    filter.isImportant = true
                case "match-case":
                    filter.isCaseSensitive = true
                case "badfilter":
                    disabled = true
                case "all":
                    all = true
                case _ where ignoredOptions.contains(option):
                    break
                case _ where option.hasPrefix("domain=") || option.hasPrefix("from="):
                    guard !scopes, let equals = option.firstIndex(of: "=") else { return nil }
                    let value = option[option.index(after: equals)...]
                    guard let domains = splitDomains(value, separator: "|"),
                          !domains.include.isEmpty || !domains.exclude.isEmpty else { return nil }
                    scopes = true
                    filter.includeDomains = domains.include
                    filter.excludeDomains = domains.exclude
                case _ where typeOptions[option] != nil:
                    filter.resourceTypes.insert(typeOptions[option]!)
                case _ where option.hasPrefix("~") && typeOptions[String(option.dropFirst())] != nil:
                    let type = typeOptions[String(option.dropFirst())]!
                    // WKWebView reports each of these pairs as one type; a
                    // negative cannot be represented without excluding both.
                    guard type != .document && type != .raw else { return nil }
                    negatedTypes.insert(type)
                default:
                    // Don't turn a redirect, removeparam, CSP, object or
                    // arbitrary unsupported action into a network block.
                    return nil
                }
            }
        }
        if all {
            guard filter.resourceTypes.isEmpty, filter.frameContext == nil, filter.pageException == nil else { return nil }
            filter.resourceTypes = Set(FilterResourceType.allCases)
        }
        if !negatedTypes.isEmpty {
            let defaults = Set(FilterResourceType.allCases).subtracting([.popup, .document])
            filter.resourceTypes = (filter.resourceTypes.isEmpty ? defaults : filter.resourceTypes).subtracting(negatedTypes)
            if filter.resourceTypes.isEmpty { return nil }
        }
        if filter.frameContext != nil, filter.resourceTypes != [.document] { return nil }

        let entireURL = patternBytes.allSatisfy { $0 == UInt8(ascii: "*") }
        if filter.pageException != nil {
            // The native top-URL condition cannot be ANDed with a separate
            // domain condition. A wildcard with domain constraints is separable.
            guard (!scopes || entireURL), filter.thirdParty == nil, filter.resourceTypes.isEmpty, !all else { return nil }
            let includes = filter.includeDomains
            let excludes = filter.excludeDomains
            guard !includes.contains(where: { include in
                excludes.contains(where: { SiteKey.host($0, belongsTo: include) })
            }) else { return nil }
        }

        let converted: ConvertedPattern
        if entireURL, !filter.includeDomains.isEmpty || (filter.pageException != nil && !filter.excludeDomains.isEmpty) {
            converted = ConvertedPattern(regex: ".*", anchorHost: nil, token: nil)
        } else {
            guard let value = convertPattern(bytes: patternBytes) else { return nil }
            converted = value
        }
        filter.urlRegex = converted.regex
        filter.endURLRegex = converted.endRegex
        filter.anchorHost = converted.anchorHost
        filter.token = converted.token
        let hasConstraint = converted.anchorHost != nil || !filter.includeDomains.isEmpty || (entireURL && filter.pageException != nil && scopes)
        if !hasConstraint, (converted.token?.utf8.count ?? 0) < 4 { return nil }
        // Use the original pattern (lowercased only when case is immaterial)
        // and a deterministic set of semantics. Preserve source ordering only
        // when it affects meaning, not when options were permuted.
        let pattern = String(decoding: patternBytes, as: UTF8.self)
        let patternKey = filter.isCaseSensitive ? pattern : pattern.lowercased()
        filter.canonicalKey = [
            isException ? "allow" : "block", filter.isCaseSensitive ? "case" : "caseless", patternKey,
            filter.isImportant ? "important" : "", filter.pageException?.rawValue ?? "",
            filter.frameContext?.rawValue ?? "", filter.thirdParty.map { $0 ? "3p" : "1p" } ?? "",
            filter.resourceTypes.map(\.rawValue).sorted().joined(separator: ","),
            Set(filter.includeDomains).sorted().joined(separator: "|"),
            Set(filter.excludeDomains).sorted().joined(separator: "|"),
        ].joined(separator: "\u{1F}")
        return (filter, disabled)
    }

    struct ConvertedPattern {
        var regex: String
        var endRegex: String? = nil
        var anchorHost: String?
        var token: String?
    }

    static let optionCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789~_,=|.-:*")

    /// The bytes of `optionCharacters`, as a lookup table.
    private static let optionByteTable: [Bool] = {
        var table = [Bool](repeating: false, count: 256)
        for character in optionCharacters { table[Int(character.asciiValue!)] = true }
        return table
    }()

    @inline(__always)
    static func isOptionByte(_ byte: UInt8) -> Bool { optionByteTable[Int(byte)] }

    static let separatorClass = "[^a-zA-Z0-9_.%-]"
    private static let separatorClassBytes = Array(separatorClass.utf8)
    private static let hostAnchorBytes = Array("^[a-z][a-z0-9.+-]*://([^/?#@]*\\.)?".utf8)

    /// Converts an ABP pattern to the regular-expression subset WebKit accepts.
    static func convertPattern(_ input: String) -> ConvertedPattern? {
        convertPattern(bytes: Array(input.utf8)[...])
    }

    static func convertPattern(bytes pattern: ArraySlice<UInt8>) -> ConvertedPattern? {
        guard pattern.allSatisfy({ $0 < 0x80 }) else { return nil }
        // Raw regex filters ("/ads[0-9]+/") use syntax WebKit doesn't support.
        if pattern.count > 2, pattern.first == UInt8(ascii: "/"), pattern.last == UInt8(ascii: "/") { return nil }

        var start = pattern.startIndex
        var end = pattern.endIndex
        var regex: [UInt8] = []
        regex.reserveCapacity(pattern.count * 2 + 40)
        var anchorHost: String?
        var hostBoundary: Int?
        if pattern.hasPrefix("||") {
            start += 2
            regex.append(contentsOf: hostAnchorBytes)
            var hostEnd = start
            while hostEnd < end, isAlphanumeric(pattern[hostEnd]) || pattern[hostEnd] == 0x2E || pattern[hostEnd] == 0x2D {
                hostEnd += 1
            }
            let host = pattern[start..<hostEnd].map(asciiLowercased)
            guard !host.isEmpty else { return nil }
            if hostEnd < end, "^/:?#|".utf8.contains(pattern[hostEnd]) {
                anchorHost = String(decoding: host, as: UTF8.self)
                hostBoundary = hostEnd
            }
        } else if pattern.hasPrefix("|") {
            start += 1
            regex.append(UInt8(ascii: "^"))
        }
        var endAnchor = false
        if end > start, pattern[end - 1] == UInt8(ascii: "|") {
            end -= 1
            endAnchor = true
        }
        // Leading/trailing wildcards add nothing.
        while start < end, pattern[start] == UInt8(ascii: "*") { start += 1 }
        while end > start, pattern[end - 1] == UInt8(ascii: "*") { end -= 1; endAnchor = false }
        if start == end && anchorHost == nil { return nil }

        // Literal characters in the token; escapes aren't part of it.
        var token: [UInt8] = []
        var current: [UInt8] = []
        var index = start
        var endRegex: String?
        while index < end {
            let byte = pattern[index]
            switch byte {
            case UInt8(ascii: "*"):
                regex.append(UInt8(ascii: "."))
                regex.append(UInt8(ascii: "*"))
                if current.count > token.count { token = current }
                current.removeAll(keepingCapacity: true)
            case UInt8(ascii: "^"):
                // An authority-only HTTP/WS URL is canonicalized with a
                // trailing slash by WebKit, so only path separators need
                // an end companion. Avoid duplicating ~100k hostname rules.
                if index + 1 == end, index != hostBoundary {
                    endRegex = String(decoding: regex, as: UTF8.self) + "$"
                }
                // This is a host boundary, not a delimiter in userinfo.
                regex.append(contentsOf: index == hostBoundary ? Array("[/:?#]".utf8) : separatorClassBytes)
                if current.count > token.count { token = current }
                current.removeAll(keepingCapacity: true)
            case UInt8(ascii: "."), UInt8(ascii: "+"), UInt8(ascii: "?"), UInt8(ascii: "{"), UInt8(ascii: "}"),
                 UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "\\"),
                 UInt8(ascii: "$"), UInt8(ascii: "|"):
                regex.append(UInt8(ascii: "\\"))
                regex.append(byte)
                current.append(byte)
            default:
                regex.append(byte)
                current.append(byte)
            }
            index += 1
        }
        if current.count > token.count { token = current }
        if endAnchor { regex.append(UInt8(ascii: "$")) }
        return ConvertedPattern(regex: String(decoding: regex, as: UTF8.self), endRegex: endRegex, anchorHost: anchorHost,
                                token: token.count >= 3 ? String(decoding: token.map(asciiLowercased), as: UTF8.self) : nil)
    }
}

extension Array where Element == UInt8 {
    func hasPrefix(_ prefix: StaticString) -> Bool {
        self[...].hasPrefix(prefix)
    }

    /// The byte offsets of the first occurrence of an ASCII string.
    func firstRange(of needle: StaticString) -> Range<Int>? {
        firstRange(of: UnsafeBufferPointer(start: needle.utf8Start, count: needle.utf8CodeUnitCount))
    }

    func firstRange(of needle: [UInt8]) -> Range<Int>? {
        needle.withUnsafeBufferPointer { firstRange(of: $0) }
    }

    func firstRange(of needle: UnsafeBufferPointer<UInt8>) -> Range<Int>? {
        let n = needle.count
        guard n > 0, count >= n else { return nil }
        let head = needle[0]
        var index = 0
        let last = count - n
        while index <= last {
            if self[index] == head {
                var offset = 1
                while offset < n, self[index + offset] == needle[offset] { offset += 1 }
                if offset == n { return index..<(index + n) }
            }
            index += 1
        }
        return nil
    }
}

extension ArraySlice where Element == UInt8 {
    func hasPrefix(_ prefix: StaticString) -> Bool {
        let n = prefix.utf8CodeUnitCount
        guard count >= n else { return false }
        let bytes = UnsafeBufferPointer(start: prefix.utf8Start, count: n)
        var index = startIndex
        for byte in bytes {
            if self[index] != byte { return false }
            index += 1
        }
        return true
    }
}

extension String {
    /// The String range of a range of UTF-8 byte offsets.
    func utf8Range(_ range: Range<Int>) -> Range<String.Index> {
        let lower = utf8.index(utf8.startIndex, offsetBy: range.lowerBound)
        let upper = utf8.index(lower, offsetBy: range.count)
        return lower..<upper
    }
}
