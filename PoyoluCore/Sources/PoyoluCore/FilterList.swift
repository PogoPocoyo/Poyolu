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
    ]

    public static let defaultEnabledIDs = ["easylist", "easyprivacy", "easylist-cookie", "ubo-filters", "peter-lowe"]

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

public struct NetworkFilter: Equatable, Sendable {
    public var raw: String
    /// WebKit-compatible regular expression for the URL.
    public var urlRegex: String
    public var isException: Bool
    /// nil = any party; true = third-party only; false = first-party only.
    public var thirdParty: Bool?
    /// Empty = all types.
    public var resourceTypes: Set<FilterResourceType>
    public var includeDomains: [String]
    public var excludeDomains: [String]
    /// "@@...$document" / "$elemhide": turns off all filtering on matching pages.
    public var isPageAllowlist: Bool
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

    public init() {}

    public mutating func append(_ other: ParsedFilterList) {
        network += other.network
        cosmetic += other.cosmetic
        scriptlets += other.scriptlets
        unsupported += other.unsupported
    }
}

/// Parses Adblock Plus / uBlock Origin style filter lists into the subset
/// that iOS can apply: network rules, element hiding and a set of scriptlets.
public enum FilterParser {
    public static func parse(_ text: String) -> ParsedFilterList {
        var result = ParsedFilterList()
        text.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("[") { return }
            if line.hasPrefix("!") {
                if result.title == nil, line.lowercased().hasPrefix("! title:") {
                    result.title = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                }
                return
            }
            // "#" alone starts a comment in hosts-style lists; "##"/"#@#" are cosmetic.
            if line.hasPrefix("#") && !line.hasPrefix("##") && !line.hasPrefix("#@#") { return }
            parseLine(line, into: &result)
        }
        return result
    }

    static func parseLine(_ line: String, into result: inout ParsedFilterList) {
        if let range = line.range(of: "#@#+js(") ?? line.range(of: "##+js(") {
            if let scriptlet = parseScriptlet(line, markerRange: range) {
                result.scriptlets.append(scriptlet)
            } else {
                result.unsupported += 1
            }
            return
        }
        for marker in ["#?#", "#@?#", "#$#", "#@$#", "#%#", "#@%#", "$$", "$@$", "##^", "#@#^"] where line.contains(marker) {
            result.unsupported += 1
            return
        }
        if let range = line.range(of: "#@#") ?? line.range(of: "##") {
            if let cosmetic = parseCosmetic(line, markerRange: range) {
                result.cosmetic.append(cosmetic)
            } else {
                result.unsupported += 1
            }
            return
        }
        if let network = parseNetwork(line) {
            result.network.append(network)
        } else {
            result.unsupported += 1
        }
    }

    // MARK: Domains

    static func splitDomains(_ text: Substring, separator: Character) -> (include: [String], exclude: [String])? {
        var include: [String] = []
        var exclude: [String] = []
        for part in text.split(separator: separator) {
            var domain = part.trimmingCharacters(in: .whitespaces).lowercased()
            let negated = domain.hasPrefix("~")
            if negated { domain.removeFirst() }
            // Entity ("google.*") and regex domains can't be expressed in WebKit.
            guard !domain.isEmpty, !domain.contains("*"), !domain.hasPrefix("/"),
                  domain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
            else { return nil }
            if negated { exclude.append(domain) } else { include.append(domain) }
        }
        return (include, exclude)
    }

    // MARK: Cosmetic

    static let unsupportedSelectorParts = [
        ":has-text(", ":-abp-", ":upward(", ":xpath(", ":matches-css", ":matches-path(", ":matches-attr(",
        ":matches-media(", ":matches-prop(", ":min-text-length(", ":others(", ":watch-attr(", ":remove(",
        ":remove-attr(", ":remove-class(", ":style(", ":spath(", ":if(", ":if-not(", ":nth-ancestor(",
        ":contains(", ":shadow-root",
    ]

    static func parseCosmetic(_ line: String, markerRange: Range<String.Index>) -> CosmeticFilter? {
        let isException = line[markerRange] == "#@#"
        let selector = String(line[markerRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard isPlausibleSelector(selector),
              let domains = splitDomains(line[..<markerRange.lowerBound], separator: ",")
        else { return nil }
        return CosmeticFilter(selector: selector, includeDomains: domains.include,
                              excludeDomains: domains.exclude, isException: isException)
    }

    /// Rejects selectors that WebKit's content-blocker compiler could choke on.
    static func isPlausibleSelector(_ selector: String) -> Bool {
        guard !selector.isEmpty, selector.count <= 1000, selector.allSatisfy(\.isASCII) else { return false }
        if selector.contains("{") || selector.contains("}") || selector.hasPrefix("+js") { return false }
        let lower = selector.lowercased()
        if unsupportedSelectorParts.contains(where: { lower.contains($0) }) { return false }
        var parens = 0, brackets = 0
        var quote: Character?
        for character in selector {
            if let open = quote {
                if character == open { quote = nil }
                continue
            }
            switch character {
            case "\"", "'": quote = character
            case "(": parens += 1
            case ")": parens -= 1
            case "[": brackets += 1
            case "]": brackets -= 1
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
        return parts.map { part in
            if part.count >= 2, let first = part.first, (first == "'" || first == "\""), part.last == first {
                return String(part.dropFirst().dropLast())
            }
            return part
        }.filter { !$0.isEmpty }
    }

    // MARK: Network

    static let typeOptions: [String: FilterResourceType] = [
        "script": .script, "image": .image, "stylesheet": .styleSheet, "css": .styleSheet,
        "font": .font, "media": .media, "xmlhttprequest": .raw, "xhr": .raw, "subdocument": .document,
        "frame": .document, "popup": .popup, "ping": .ping, "websocket": .websocket, "other": .raw,
        "object": .media, "object-subrequest": .media, "beacon": .ping,
    ]
    static let ignoredOptions: Set<String> = ["important", "match-case", "all", "first-party", "1p", "third-party", "3p", "~third-party", "~first-party", "~1p", "~3p", "_", "__"]

    static func parseNetwork(_ rawLine: String) -> NetworkFilter? {
        var line = rawLine
        let isException = line.hasPrefix("@@")
        if isException { line.removeFirst(2) }

        var pattern = line
        var optionsText = ""
        if let dollar = line.lastIndex(of: "$") {
            let remainder = line[line.index(after: dollar)...]
            if !remainder.isEmpty, remainder.allSatisfy({ optionCharacters.contains($0) }) {
                pattern = String(line[..<dollar])
                optionsText = String(remainder)
            }
        }

        var filter = NetworkFilter(raw: rawLine, urlRegex: "", isException: isException, thirdParty: nil,
                                   resourceTypes: [], includeDomains: [], excludeDomains: [],
                                   isPageAllowlist: false, anchorHost: nil, token: nil)
        var negatedTypes: Set<FilterResourceType> = []
        var pageLevel = false

        if !optionsText.isEmpty {
            for rawOption in optionsText.split(separator: ",") {
                let option = rawOption.trimmingCharacters(in: .whitespaces).lowercased()
                switch option {
                case "third-party", "3p", "~first-party", "~1p": filter.thirdParty = true
                case "~third-party", "~3p", "first-party", "1p": filter.thirdParty = false
                case "document", "doc", "elemhide", "ehide":
                    if isException { pageLevel = true } else if option.hasPrefix("doc") { filter.resourceTypes.insert(.document) } else { return nil }
                case _ where ignoredOptions.contains(option):
                    break
                case _ where option.hasPrefix("domain=") || option.hasPrefix("from="):
                    let value = option.split(separator: "=", maxSplits: 1).last ?? ""
                    guard let domains = splitDomains(value, separator: "|") else { return nil }
                    filter.includeDomains = domains.include
                    filter.excludeDomains = domains.exclude
                case _ where typeOptions[option] != nil:
                    filter.resourceTypes.insert(typeOptions[option]!)
                case _ where option.hasPrefix("~") && typeOptions[String(option.dropFirst())] != nil:
                    negatedTypes.insert(typeOptions[String(option.dropFirst())]!)
                default:
                    // redirect=, removeparam, csp, header, badfilter, denyallow, ... aren't
                    // possible with WebKit content blockers.
                    return nil
                }
            }
        }
        if !negatedTypes.isEmpty {
            filter.resourceTypes = (filter.resourceTypes.isEmpty ? Set(FilterResourceType.allCases) : filter.resourceTypes)
                .subtracting(negatedTypes)
            if filter.resourceTypes.isEmpty { return nil }
        }

        guard let converted = convertPattern(pattern) else { return nil }
        filter.urlRegex = converted.regex
        filter.anchorHost = converted.anchorHost
        filter.token = converted.token

        if pageLevel {
            // Allowlist pages on the anchored host (or the domain= list).
            filter.isPageAllowlist = true
            if filter.includeDomains.isEmpty, let host = converted.anchorHost {
                filter.includeDomains = [host]
            }
            guard !filter.includeDomains.isEmpty else { return nil }
            filter.urlRegex = ".*"
            filter.excludeDomains = []
            filter.resourceTypes = []
            filter.thirdParty = nil
            return filter
        }

        // Refuse patterns so short they'd block half the web.
        let hasConstraint = converted.anchorHost != nil || !filter.includeDomains.isEmpty
        if !hasConstraint, (converted.token?.count ?? 0) < 4 { return nil }
        return filter
    }

    struct ConvertedPattern {
        var regex: String
        var anchorHost: String?
        var token: String?
    }

    static let optionCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789~_,=|.-:*")

    static let separatorClass = "[^a-zA-Z0-9_.%-]"

    /// Converts an ABP pattern to the regular-expression subset WebKit accepts.
    static func convertPattern(_ input: String) -> ConvertedPattern? {
        var pattern = input
        guard pattern.allSatisfy(\.isASCII) else { return nil }
        // Raw regex filters ("/ads[0-9]+/") use syntax WebKit doesn't support.
        if pattern.count > 2, pattern.hasPrefix("/"), pattern.hasSuffix("/") { return nil }

        var regex = ""
        var anchorHost: String?
        if pattern.hasPrefix("||") {
            pattern.removeFirst(2)
            regex = "^[a-z][a-z0-9.+-]*://([^/?#]*\\.)?"
            let hostEnd = pattern.firstIndex(where: { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) ?? pattern.endIndex
            let host = String(pattern[..<hostEnd]).lowercased()
            if !host.isEmpty, host.contains(".") || hostEnd != pattern.endIndex { anchorHost = host }
        } else if pattern.hasPrefix("|") {
            pattern.removeFirst()
            regex = "^"
        }
        var endAnchor = false
        if pattern.hasSuffix("|") {
            pattern.removeLast()
            endAnchor = true
        }
        // Leading/trailing wildcards add nothing.
        while pattern.hasPrefix("*") { pattern.removeFirst() }
        while pattern.hasSuffix("*") { pattern.removeLast(); endAnchor = false }
        if pattern.isEmpty && anchorHost == nil { return nil }

        var tokens: [String] = []
        var current = ""
        for character in pattern {
            switch character {
            case "*":
                regex += ".*"
                tokens.append(current); current = ""
            case "^":
                regex += separatorClass
                tokens.append(current); current = ""
            case ".", "+", "?", "{", "}", "(", ")", "[", "]", "\\", "$", "|":
                regex += "\\" + String(character)
                current.append(character)
            default:
                regex.append(character)
                current.append(character)
            }
        }
        tokens.append(current)
        if endAnchor { regex += "$" }
        let token = tokens.max(by: { $0.count < $1.count }).map { $0.lowercased() }
        return ConvertedPattern(regex: regex, anchorHost: anchorHost,
                                token: (token?.count ?? 0) >= 3 ? token : nil)
    }
}
