import Foundation

/// Native handoff deliberately accepts only stable public HTTPS media
/// addresses; signed, blob and credential-bearing media stay in WebKit.
public enum NativeVideoPolicy {
    public static func source(_ url: URL?) -> VideoSources.Kind? {
        guard let url = DownloadPolicy.durableURL(url) else { return nil }
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v", "mov": return .file
        case "m3u8": return .stream
        default: return nil
        }
    }

    /// A quality limit, not a promise of a fixed rendition. AVPlayer can
    /// still choose a smaller rendition when the connection requires it.
    public struct Quality: Equatable, Sendable, Identifiable {
        public let width: Int
        public let height: Int
        public let bandwidth: Int
        public var id: Int { height }

        public init(width: Int, height: Int, bandwidth: Int) {
            self.width = width
            self.height = height
            self.bandwidth = bandwidth
        }
    }

    public static func qualities(_ variants: [HLSPlaylist.Variant]) -> [Quality] {
        var byHeight: [Int: Quality] = [:]
        for variant in variants {
            guard source(variant.url) == .stream,
                  let width = variant.width, let height = variant.height,
                  (1...8192).contains(width), (1...8192).contains(height),
                  variant.bandwidth > 0 else { continue }
            let quality = Quality(width: width, height: height, bandwidth: variant.bandwidth)
            if byHeight[height].map({ $0.bandwidth < quality.bandwidth }) ?? true {
                byHeight[height] = quality
            }
        }
        return byHeight.values.sorted { $0.height < $1.height }
    }

    /// Do not offer native handoff for encrypted playlists, even when the
    /// encryption is conventional AES rather than commercial DRM.
    public static func isClearPlaylist(_ text: String) -> Bool {
        guard text.hasPrefix("#EXTM3U"), !HLSPlaylist.isProtected(text) else { return false }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-KEY:") || line.hasPrefix("#EXT-X-SESSION-KEY:") {
                if HLSPlaylist.attributes(String(line.split(separator: ":", maxSplits: 1)[1]))["METHOD"] != "NONE" {
                    return false
                }
            }
        }
        return true
    }
}
