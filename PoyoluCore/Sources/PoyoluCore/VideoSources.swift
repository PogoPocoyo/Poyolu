import Foundation

/// Choosing what "Download Video" saves: the best video a page plays.
public enum VideoSources {
    public enum Kind: String, Codable, Sendable { case file, stream }

    public struct Candidate: Equatable, Sendable {
        public var url: URL
        public var kind: Kind
        /// Height in pixels when the page or address says so (e.g. 1080).
        public var height: Int?

        public init(url: URL, kind: Kind, height: Int? = nil) {
            self.url = url
            self.kind = kind
            self.height = height
        }
    }

    static let fileExtensions: Set<String> = ["mp4", "m4v", "mov", "webm", "mkv", "3gp"]
    static let streamExtensions: Set<String> = ["m3u8"]

    /// What kind of video an address is, from its extension (or the
    /// common mime hints in it), or nil when it isn't one.
    public static func kind(of url: URL) -> Kind? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        let ext = url.pathExtension.lowercased()
        if streamExtensions.contains(ext) { return .stream }
        if fileExtensions.contains(ext) { return .file }
        let text = url.absoluteString.lowercased()
        if text.contains(".m3u8") || text.contains("mpegurl") { return .stream }
        if text.contains("mime=video%2fmp4") || text.contains("mime=video/mp4") { return .file }
        return nil
    }

    /// A height the address or a label mentions: 2160p, 1080, "720p", 4k.
    public static func height(in text: String) -> Int? {
        let lower = text.lowercased()
        if lower.contains("4k") || lower.contains("uhd") { return 2160 }
        var best: Int?
        let pattern = try? NSRegularExpression(pattern: "(?<![0-9])(2160|1440|1080|720|540|480|360|240|144)p?(?![0-9])")
        let range = NSRange(lower.startIndex..., in: lower)
        pattern?.enumerateMatches(in: lower, range: range) { match, _, _ in
            guard let match, let r = Range(match.range(at: 1), in: lower), let value = Int(lower[r]) else { return }
            best = max(best ?? 0, value)
        }
        return best
    }

    /// The best of what a page offers. A stream's master playlist is
    /// preferred, since it lists every quality; otherwise the tallest file.
    public static func best(_ candidates: [Candidate]) -> Candidate? {
        var seen = Set<String>()
        let unique = candidates.filter { seen.insert($0.url.absoluteString).inserted }
        if let stream = unique.first(where: { $0.kind == .stream }) { return stream }
        return unique.enumerated().max { a, b in
            let ha = a.element.height ?? 0, hb = b.element.height ?? 0
            return ha == hb ? a.offset > b.offset : ha < hb
        }?.element
    }
}

/// The parts of an HLS playlist needed to pick the best quality.
public enum HLSPlaylist {
    public struct Variant: Equatable, Sendable {
        public var url: URL
        public var bandwidth: Int
        public var width: Int?
        public var height: Int?
    }

    public static func isMaster(_ text: String) -> Bool { text.contains("#EXT-X-STREAM-INF") }

    /// True when the stream is locked with DRM, which can't be saved.
    public static func isProtected(_ text: String) -> Bool {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("#EXT-X-KEY") || line.hasPrefix("#EXT-X-SESSION-KEY") {
            let upper = line.uppercased()
            if upper.contains("METHOD=SAMPLE-AES") || upper.contains("SKD://") || upper.contains("KEYFORMAT=\"COM.APPLE.STREAMINGKEYDELIVERY\"")
                || upper.contains("WIDEVINE") || upper.contains("PLAYREADY") { return true }
        }
        return false
    }

    public static func variants(in text: String, base: URL) -> [Variant] {
        var result: [Variant] = []
        var pending: [String: String]?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = attributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            } else if let attrs = pending, !line.isEmpty, !line.hasPrefix("#") {
                pending = nil
                guard let url = URL(string: line, relativeTo: base)?.absoluteURL else { continue }
                let size = attrs["RESOLUTION"]?.lowercased().split(separator: "x").compactMap { Int($0) }
                result.append(Variant(url: url,
                                      bandwidth: Int(attrs["BANDWIDTH"] ?? attrs["AVERAGE-BANDWIDTH"] ?? "") ?? 0,
                                      width: size?.count == 2 ? size?[0] : nil,
                                      height: size?.count == 2 ? size?[1] : nil))
            }
        }
        return result
    }

    /// The highest quality: tallest picture, then highest bit rate.
    public static func best(_ variants: [Variant]) -> Variant? {
        variants.max { a, b in
            let ha = a.height ?? 0, hb = b.height ?? 0
            return ha == hb ? a.bandwidth < b.bandwidth : ha < hb
        }
    }

    static func attributes(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = "", value = "", inKey = true, quoted = false
        func flush() {
            let k = key.trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { result[k.uppercased()] = value }
            key = ""; value = ""; inKey = true
        }
        for ch in text {
            if inKey {
                if ch == "=" { inKey = false } else if ch == "," { flush() } else { key.append(ch) }
            } else if ch == "\"" {
                quoted.toggle()
            } else if ch == "," && !quoted {
                flush()
            } else {
                value.append(ch)
            }
        }
        flush()
        return result
    }
}
