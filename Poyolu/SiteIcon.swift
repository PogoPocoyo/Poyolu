import PoyoluCore
import SwiftUI
import WebKit

/// Learn icons only while visiting a page. Opening the Library, suggestions
/// or Essentials must not contact every site in them. A Private WebTab owns
/// its own small cache, even when cookie sharing is enabled.
@MainActor
@Observable
final class SiteIcons {
    static let normal = SiteIcons(limit: 256)
    private let images = NSCache<NSString, UIImage>()
    private var revision = 0

    init(limit: Int = 16) { images.countLimit = limit }

    private func key(_ url: URL?, profile: UUID?) -> NSString? {
        guard let url, let host = url.host, let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return "\(profile?.uuidString ?? "-")|\(scheme)|\(host.lowercased())|\(url.port ?? -1)" as NSString
    }

    func image(for url: URL?, profile: UUID?) -> UIImage? {
        _ = revision
        guard let key = key(url, profile: profile) else { return nil }
        return images.object(forKey: key)
    }

    func clear() {
        images.removeAllObjects()
        revision &+= 1
    }

    func discover(in view: WKWebView, profile: UUID?) async {
        guard let url = view.url, let key = key(url, profile: profile),
              images.object(forKey: key) == nil else { return }
        guard let encoded = try? await view.callAsyncJavaScript(Self.readIcon, arguments: [:], in: nil,
                                                               contentWorld: .defaultClient) as? String,
              !Task.isCancelled, view.url == url, encoded.utf8.count <= 32768,
              let data = Data(base64Encoded: encoded), let image = UIImage(data: data) else { return }
        images.setObject(image, forKey: key)
        revision &+= 1
    }

    // Use the page's WebKit context and browser security checks. No referral,
    // credentials, disk cache, or third-party lookup service. Return only a
    // bounded, rasterized PNG across the content-world boundary.
    static let readIcon = #"""
    if (!['https:', 'http:'].includes(location.protocol)) return null;
    const candidates = new Set();
    for (const link of document.querySelectorAll('link[rel][href]')) {
        if (!/(^|\s)(icon|apple-touch-icon(-precomposed)?)(\s|$)/i.test(link.rel)) continue;
        try {
            const url = new URL(link.href);
            if (url.username || url.password || url.href.length > 131072) continue;
            if (url.origin === location.origin || url.protocol === 'https:' || /^data:image\//i.test(url.href))
                candidates.add(url.href);
        } catch {}
        if (candidates.size === 3) break;
    }
    candidates.add(location.origin + '/favicon.ico');
    const abort = new AbortController();
    const timeout = setTimeout(() => abort.abort(), 4000);
    try {
        for (const src of candidates) {
            if (abort.signal.aborted) break;
            let objectURL;
            try {
                const res = await fetch(src, {credentials:'omit', cache:'no-store', referrerPolicy:'no-referrer',
                                              redirect:'error', signal:abort.signal});
                if (!res.ok || !res.body) continue;
                const reader = res.body.getReader();
                const parts = [];
                let size = 0;
                while (true) {
                    const {done, value} = await reader.read();
                    if (done) break;
                    size += value.length;
                    if (size > 524288) { await reader.cancel(); break; }
                    parts.push(value);
                }
                if (!size || size > 524288) continue;
                const image = new Image();
                objectURL = URL.createObjectURL(new Blob(parts, {type:res.headers.get('content-type') || ''}));
                image.src = objectURL;
                await image.decode();
                const w = image.naturalWidth, h = image.naturalHeight;
                if (w < 8 || h < 8 || w > 2048 || h > 2048) continue;
                const canvas = document.createElement('canvas');
                canvas.width = canvas.height = 64;
                const scale = 64 / Math.max(w,h);
                canvas.getContext('2d').drawImage(image, (64-w*scale)/2, (64-h*scale)/2, w*scale, h*scale);
                return canvas.toDataURL('image/png').split(',')[1];
            } catch {
                // Try the next declared icon, then the conventional path.
            } finally {
                if (objectURL) URL.revokeObjectURL(objectURL);
            }
        }
        return null;
    } finally { clearTimeout(timeout); }
    """#
}

struct SiteIcon: View {
    @Environment(BrowserModel.self) private var model
    let url: URL?
    let size: CGFloat
    var privateTabID: UUID? = nil

    private var image: UIImage? {
        if let privateTabID {
            return model.webTab(for: privateTabID)?.icons.image(for: url, profile: nil)
        }
        return SiteIcons.normal.image(for: url, profile: model.profiles.preferredID)
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "globe").font(.system(size: size * 0.74)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
