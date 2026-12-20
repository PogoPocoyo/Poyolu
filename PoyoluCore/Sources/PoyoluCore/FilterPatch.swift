import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// Differential filter updates. Restrict patches to the publisher's origin.
/// A failed, expired or unsupported patch falls back to the full subscription.
public enum FilterPatch {
    public static func location(header: String, base: URL) -> URL? {
        for line in header.prefix(8192).split(whereSeparator: \.isNewline).prefix(60) {
            guard line.lowercased().hasPrefix("! diff-path:") else { continue }
            let value = line.dropFirst(12).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, !value.hasPrefix("%"),
                  let url = URL(string: value, relativeTo: base)?.absoluteURL,
                  url.scheme == "https", url.host == base.host, url.port == base.port,
                  url.user == nil, url.password == nil else { return nil }
            return url
        }
        return nil
    }

    #if canImport(CryptoKit)
    public static func apply(_ patch: Data, name: String?, to original: Data) -> Data? {
        guard patch.count <= 2_000_000, original.count <= 16_000_000,
              let body = String(data: patch, encoding: .utf8),
              let source = String(data: original, encoding: .utf8) else { return nil }
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        var i = 0
        while i < lines.count {
            let header = lines[i]
            i += 1
            guard header.hasPrefix("diff ") else { continue }
            var fields: [Substring: Substring] = [:]
            for field in header.split(separator: " ") {
                let pair = field.split(separator: ":", maxSplits: 1)
                if pair.count == 2 { fields[pair[0]] = pair[1] }
            }
            guard let n = fields["lines"].flatMap({ Int($0) }), n > 0, n <= lines.count - i else { return nil }
            let end = i + n
            if let name, fields["name"] != Substring(name) { i = end; continue }
            guard let sum = fields["checksum"], (10...40).contains(sum.count) else { return nil }
            let base = source.split(separator: "\n", omittingEmptySubsequences: false)
            var result: [Substring] = []
            var cursor = 0
            // RCS line numbers refer to the original. Copy forward once.
            while i < end {
                let command = lines[i].split(separator: " ")
                i += 1
                guard command.count == 2, let op = command[0].first, op == "a" || op == "d",
                      let index = Int(command[0].dropFirst()), index >= 0, index <= base.count,
                      let count = Int(command[1]), count > 0 else { return nil }
                let at = op == "a" ? index : index - 1
                guard at >= cursor else { return nil }
                result.append(contentsOf: base[cursor..<at])
                cursor = at
                if op == "a" {
                    guard count <= end - i else { return nil }
                    result.append(contentsOf: lines[i..<(i + count)])
                    i += count
                } else {
                    guard count <= base.count - cursor else { return nil }
                    cursor += count
                }
            }
            result.append(contentsOf: base[cursor...])
            let data = Data(result.joined(separator: "\n").utf8)
            // Protocol integrity check, not authentication. HTTPS supplies trust.
            let digest = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard digest.hasPrefix(sum), data.count <= 16_000_000 else { return nil }
            return data
        }
        return nil
    }
    #endif
}
