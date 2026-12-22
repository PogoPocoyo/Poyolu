import Foundation

/// The scriptlets Poyolu implements (in the app's scriptlets.js), with the
/// aliases filter lists use for them.
public enum ScriptletLibrary {
    public static let aliases: [String: String] = [
        "poyolu-video": "poyolu-video",
        "prevent-settimeout": "no-setTimeout-if", "prevent-setinterval": "no-setInterval-if",
        "prevent-window-open": "no-window-open-if",
        "prevent-requestanimationframe": "no-requestAnimationFrame-if",
        "no-requestanimationframe-if": "no-requestAnimationFrame-if", "noraif": "no-requestAnimationFrame-if",
        "prevent-eval-if": "prevent-eval-if", "noeval-if": "prevent-eval-if",
        "fuckadblock-3.2.0": "adblock-defuser", "fab-3.2.0": "adblock-defuser",
        "fuckadblock": "adblock-defuser", "no-fab": "adblock-defuser",
        "set-constant": "set-constant", "set": "set-constant",
        "abort-on-property-read": "abort-on-property-read", "aopr": "abort-on-property-read",
        "abort-on-property-write": "abort-on-property-write", "aopw": "abort-on-property-write",
        "abort-current-script": "abort-current-script", "acs": "abort-current-script",
        "abort-current-inline-script": "abort-current-script", "acis": "abort-current-script",
        "no-settimeout-if": "no-setTimeout-if", "nostif": "no-setTimeout-if", "settimeout-defuser": "no-setTimeout-if",
        "no-setinterval-if": "no-setInterval-if", "nosiif": "no-setInterval-if", "setinterval-defuser": "no-setInterval-if",
        "remove-attr": "remove-attr", "ra": "remove-attr",
        "remove-class": "remove-class", "rc": "remove-class",
        "json-prune": "json-prune",
        "prevent-addeventlistener": "prevent-addEventListener", "aeld": "prevent-addEventListener",
        "addeventlistener-defuser": "prevent-addEventListener",
        "no-window-open-if": "no-window-open-if", "nowoif": "no-window-open-if", "window.open-defuser": "no-window-open-if",
        "prevent-fetch": "prevent-fetch", "no-fetch-if": "prevent-fetch",
    ]

    public static func canonicalName(_ name: String) -> String? {
        aliases[name.lowercased()]
    }

    public struct Invocation: Codable, Equatable, Sendable {
        public var name: String
        public var args: [String]
    }

    /// Scriptlets that apply to a page on `host`, with exceptions removed.
    public static func invocations(for host: String, in filters: [ScriptletFilter]) -> [Invocation] {
        func applies(_ filter: ScriptletFilter) -> Bool {
            if filter.excludeDomains.contains(where: { SiteKey.host(host, belongsTo: $0) }) { return false }
            if filter.includeDomains.isEmpty { return true }
            return filter.includeDomains.contains { SiteKey.host(host, belongsTo: $0) }
        }
        let exceptions = filters.filter { $0.isException && applies($0) }
        // "#@#+js()" with no name turns off every scriptlet on the site.
        if exceptions.contains(where: { $0.name.isEmpty }) { return [] }
        var seen = Set<Invocation>()
        var result: [Invocation] = []
        for filter in filters where !filter.isException && applies(filter) {
            let invocation = Invocation(name: filter.name, args: filter.args)
            let excepted = exceptions.contains { exception in
                (ScriptletLibrary.canonicalName(exception.name) ?? exception.name) == filter.name
                    && (exception.args.isEmpty || exception.args == filter.args)
            }
            if !excepted, seen.insert(invocation).inserted { result.append(invocation) }
        }
        return result
    }
}

extension ScriptletLibrary.Invocation: Hashable {}

/// Built once per filter generation. Keep offsets so a rule mentioning multiple
/// domains runs only once, in subscription order alongside global exceptions.
public struct ScriptletIndex: Sendable {
    private let filters: [ScriptletFilter]
    private var domains: [String: [Int]] = [:]
    private var global: [Int] = []
    public var isEmpty: Bool { filters.isEmpty }

    public init(_ filters: [ScriptletFilter]) {
        self.filters = filters
        for (offset, filter) in filters.enumerated() {
            if filter.includeDomains.isEmpty { global.append(offset) }
            for domain in filter.includeDomains {
                domains[SiteKey.normalizedHost(domain), default: []].append(offset)
            }
        }
    }

    public func invocations(for host: String) -> [ScriptletLibrary.Invocation] {
        var offsets = global
        for suffix in FilterMatcher.hostSuffixes(SiteKey.normalizedHost(host)) {
            if let matches = domains[suffix] { offsets.append(contentsOf: matches) }
        }
        guard !offsets.isEmpty else { return [] }
        // The existing evaluator handles exclusions, aliases and exceptions.
        let candidates = Set(offsets).sorted().map { filters[$0] }
        return ScriptletLibrary.invocations(for: host, in: candidates)
    }
}
