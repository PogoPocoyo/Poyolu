import Foundation
import PoyoluCore

/// No browser cookies, credentials or persistent disk cache. Bound the body
/// inspected in memory and keep redirected patches on the original host.
struct FilterDownload: Sendable {
    let url: URL
    let current: URL
    let etag: String?
    let modified: String?
    let custom: Bool

    struct Result: Sendable {
        var changed: Bool
        var etag: String?
        var modified: String?
        var patched = false
    }

    private func downloadPatch(_ patch: URL, session: URLSession) async throws -> Data {
        let (file, response) = try await session.download(for: URLRequest(url: patch, timeoutInterval: 12))
        defer { try? FileManager.default.removeItem(at: file) }
        guard response.url?.scheme == "https", response.url?.host == url.host,
              response.url?.port == url.port, (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= 2_000_000 else { throw URLError(.badServerResponse) }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }

    func fetch(session: URLSession, destination: URL) async throws -> Result {
        let old = try? Data(contentsOf: current, options: .mappedIfSafe)
        if !custom, let old, let patch = FilterPatch.location(header: String(decoding: old.prefix(8192), as: UTF8.self), base: url),
           let bytes = try? await downloadPatch(patch, session: session),
           let updated = FilterPatch.apply(bytes, name: patch.fragment, to: old), updated != old,
           FilterPatch.location(header: String(decoding: updated.prefix(8192), as: UTF8.self), base: url) != patch {
            try updated.write(to: destination, options: .atomic)
            return Result(changed: true, etag: nil, modified: nil, patched: true)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
        request.setValue("text/plain, */*;q=0.5", forHTTPHeaderField: "Accept")
        if old != nil {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            request.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
        }
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else {
            throw URLError(.badServerResponse)
        }
        if http.statusCode == 304, old != nil, etag != nil || modified != nil {
            return Result(changed: false, etag: etag, modified: modified)
        }
        guard http.statusCode == 200, http.expectedContentLength <= 16_000_000,
              let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              (1...16_000_000).contains(data.count),
              let body = String(data: data, encoding: .utf8),
              !body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<"),
              !body.contains("\0"), custom || data.count > 100 else { throw URLError(.badServerResponse) }
        if data != old { try data.write(to: destination, options: .atomic) }
        return Result(changed: data != old, etag: http.value(forHTTPHeaderField: "ETag"),
                      modified: http.value(forHTTPHeaderField: "Last-Modified"))
    }
}
