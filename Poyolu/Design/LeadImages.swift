import CryptoKit
import Foundation
import Observation
import PoyoluCore
import SwiftUI
import UIKit

/// The picture a page offers when it's shared (its `og:image`), kept on this
/// iPhone so the start page and the tab overview can lead with real photos.
///
/// The picture is fetched once, while the page itself is open (it's almost
/// always an image the page has just loaded), without cookies, and saved
/// small in Caches. Showing it later contacts no one. Private tabs never
/// save one, and clearing history removes them all.
@MainActor
@Observable
final class LeadImages {
    static let shared = LeadImages()

    /// Setting: whether pages' pictures are saved and shown.
    static let enabledKey = "poyolu.pagePictures"

    /// Page key → file name in the folder. Observed, so a picture that
    /// arrives later appears on its own.
    private(set) var files: [String: String] = [:]
    @ObservationIgnored private var order: [String] = []
    private let cache = NSCache<NSString, UIImage>()
    @ObservationIgnored private var inFlight = Set<String>()
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }()

    private static let indexKey = "poyolu.leadImages.v1"
    private static let limit = 240
    /// Saved pictures are at most this wide, in pixels.
    private nonisolated static let maxPixelWidth: CGFloat = 900

    private let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent("LeadImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    init() {
        cache.countLimit = 40
        if let saved = UserDefaults.standard.array(forKey: Self.indexKey) as? [[String]] {
            for pair in saved where pair.count == 2 {
                files[pair[0]] = pair[1]
                order.append(pair[0])
            }
        }
    }

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// The same page, whatever its #fragment.
    static func key(for page: URL) -> String {
        var components = URLComponents(url: page, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return components?.string ?? page.absoluteString
    }

    func hasImage(for page: URL?) -> Bool {
        guard isEnabled, let page else { return false }
        return files[Self.key(for: page)] != nil
    }

    /// The saved picture for a page, if there is one.
    func image(for page: URL?) -> UIImage? {
        guard isEnabled, let page, let name = files[Self.key(for: page)] else { return nil }
        if let cached = cache.object(forKey: name as NSString) { return cached }
        guard let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    /// Saves the picture a page offers. Called when a normal tab finishes
    /// loading.
    func fetch(_ imageURL: URL, for page: URL) {
        guard isEnabled, let scheme = imageURL.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return }
        let key = Self.key(for: page)
        guard files[key] == nil, inFlight.insert(key).inserted else { return }
        let name = Self.fileName(for: key)
        let destination = folder.appendingPathComponent(name)
        let session = session
        Task.detached(priority: .utility) {
            var request = URLRequest(url: imageURL)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            var saved = false
            if let result = try? await session.data(for: request),
               let response = result.1 as? HTTPURLResponse, (200..<300).contains(response.statusCode),
               result.0.count < 12_000_000,
               let jpeg = LeadImages.downscaledJPEG(result.0) {
                saved = (try? jpeg.write(to: destination, options: .atomic)) != nil
            }
            let didSave = saved
            await MainActor.run {
                LeadImages.shared.finish(key: key, name: name, saved: didSave)
            }
        }
    }

    private func finish(key: String, name: String, saved: Bool) {
        inFlight.remove(key)
        guard saved, isEnabled else { return }
        files[key] = name
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > Self.limit {
            let old = order.removeFirst()
            if let oldName = files.removeValue(forKey: old) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(oldName))
            }
        }
        saveIndex()
    }

    /// Forgets every picture (with history, or when the setting is turned off).
    func removeAll() {
        files.removeAll()
        order.removeAll()
        cache.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        saveIndex()
    }

    private func saveIndex() {
        UserDefaults.standard.set(order.compactMap { key in files[key].map { [key, $0] } }, forKey: Self.indexKey)
    }

    private static func fileName(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    private nonisolated static func downscaledJPEG(_ data: Data) -> Data? {
        guard let image = UIImage(data: data), image.size.width >= 160, image.size.height >= 100 else { return nil }
        let pixelWidth = image.size.width * image.scale
        let factor = min(1, maxPixelWidth / max(pixelWidth, 1))
        let target = CGSize(width: (pixelWidth * factor).rounded(),
                            height: (image.size.height * image.scale * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return small.jpegData(compressionQuality: 0.8)
    }

    /// Finds the picture a page offers for sharing. Runs in Poyolu's own
    /// script world, so the page can't see or change it.
    static let findScript = """
    (function () {
      function pick(selector) {
        var element = document.querySelector(selector);
        if (!element) { return null; }
        return element.getAttribute('content') || element.getAttribute('href');
      }
      return pick('meta[property="og:image:secure_url"]') || pick('meta[property="og:image"]')
        || pick('meta[name="og:image"]') || pick('meta[name="twitter:image"]')
        || pick('meta[property="twitter:image"]') || pick('meta[name="twitter:image:src"]')
        || pick('link[rel="image_src"]');
    })();
    """
}

/// A page's picture filling its frame: the photo the page offers, else the
/// picture of the page itself, else its colour and initial. The caller sets
/// the frame; the picture is clipped to it.
struct PagePicture: View {
    let url: URL?
    var title: String = ""
    var snapshot: UIImage? = nil
    /// Size of the initial on the colour fallback.
    var letterSize: CGFloat = 72

    var body: some View {
        let lead = LeadImages.shared.image(for: url)
        Color.clear
            .overlay(alignment: .top) {
                if let lead {
                    Image(uiImage: lead)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else if let snapshot {
                    Image(uiImage: snapshot)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    fallback
                }
            }
            .clipped()
            .animation(.poyoluFade, value: lead != nil)
            .accessibilityHidden(true)
    }

    private var fallback: some View {
        let color = SiteMonogram.color(for: url)
        return ZStack {
            LinearGradient(colors: [color, color.opacity(0.55), Color.black.opacity(0.85)],
                           startPoint: .topLeading, endPoint: .bottom)
            Text(SiteMonogram.letter(title: title, url: url))
                .font(.system(size: letterSize, weight: .heavy))
                .foregroundStyle(.white.opacity(0.22))
        }
    }
}
