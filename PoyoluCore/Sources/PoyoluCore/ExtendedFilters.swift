import Foundation

extension FilterParser {
    // Parse a quoted argument list, never JavaScript. Unknown names, raw code
    // and unscoped operations cannot reach the page runtime.
    static func adguardScriptlet(_ line: String, marker: Range<String.Index>) -> ScriptletFilter? {
        guard line.hasSuffix(")"), line.utf8.count <= 4096,
              let scope = splitDomains(line[..<marker.lowerBound], separator: ",") else { return nil }
        let exception = line[marker].hasPrefix("#@")
        guard exception || !scope.include.isEmpty else { return nil }
        var rest = line[marker.upperBound...].dropLast()
        var fields: [String] = []
        while !rest.isEmpty {
            rest = rest.drop(while: \.isWhitespace)
            guard let quote = rest.first, quote == "'" || quote == "\"" else { return nil }
            rest = rest.dropFirst()
            var value = ""
            while let c = rest.first, c != quote {
                rest = rest.dropFirst()
                if c == "\\", let next = rest.first, next == quote || next == "\\" {
                    value.append(next)
                    rest = rest.dropFirst()
                } else { value.append(c) }
            }
            guard rest.first == quote else { return nil }
            fields.append(value)
            rest = rest.dropFirst().drop(while: \.isWhitespace)
            if rest.isEmpty { break }
            guard rest.first == ",", rest.count > 1 else { return nil }
            rest = rest.dropFirst()
        }
        guard let first = fields.first else { return nil }
        var name = first
        if name.hasPrefix("ubo-") { name.removeFirst(4) }
        if name.hasSuffix(".js") { name.removeLast(3) }
        guard let canonical = ScriptletLibrary.canonicalName(name) else { return nil }
        return ScriptletFilter(name: canonical, args: Array(fields.dropFirst()), includeDomains: scope.include,
                               excludeDomains: scope.exclude, isException: exception)
    }

    // Only handle a terminal literal text condition with an optional bounded
    // ancestor step. Never strip an unsupported condition and hide its parent.
    static func proceduralRule(_ line: String, marker: Range<String.Index>) -> ScriptletFilter? {
        guard line.utf8.count <= 1500, line.hasSuffix(")"),
              let scope = splitDomains(line[..<marker.lowerBound], separator: ",") else { return nil }
        let exception = line[marker].hasPrefix("#@")
        guard exception || !scope.include.isEmpty else { return nil }
        var rest = trimmedWhitespace(line[marker.upperBound...])
        var levels = 0
        if let suffix = rest.range(of: ":upward(", options: .backwards) {
            guard let n = Int(rest[suffix.upperBound...].dropLast()), (1...5).contains(n) else { return nil }
            levels = n
            rest = String(rest[..<suffix.lowerBound])
        }
        for token in [":contains(", ":has-text(", ":-abp-contains("] {
            guard let pos = rest.range(of: token), rest.hasSuffix(")") else { continue }
            let selector = trimmedWhitespace(rest[..<pos.lowerBound])
            var needle = trimmedWhitespace(rest[pos.upperBound...].dropLast())
            if let q = needle.first, q == "'" || q == "\"", needle.last == q, needle.count >= 2 {
                needle = String(needle.dropFirst().dropLast())
            }
            guard isPlausibleSelector(selector), selector != "*", !selector.contains(","),
                  !needle.isEmpty, needle.utf8.count <= 120, !needle.hasPrefix("/"),
                  !needle.contains("("), !needle.contains(")") else { return nil }
            return ScriptletFilter(name: "poyolu-text", args: [selector, needle, String(levels)],
                                   includeDomains: scope.include, excludeDomains: scope.exclude, isException: exception)
        }
        return nil
    }
}
