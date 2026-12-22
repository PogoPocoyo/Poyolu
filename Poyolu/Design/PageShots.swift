import CryptoKit
import Foundation
import ImageIO
import Observation
import PoyoluCore
import SwiftUI
import UIKit

/// A picture of how each page really looks, taken on this iPhone just after
/// the page loads (at the top of the page), and kept small in Caches so the
/// start page and the tab overview can show it later, even for pages that
/// aren't open. Nothing is fetched: it's a snapshot of what was on screen.
/// Private tabs never save one, and clearing history removes them all.
@MainActor
@Observable
final class PageShots {
    static let shared = PageShots()

    /// Setting: whether page snapshots are saved and shown.
    static let enabledKey = "poyolu.pageSnapshots"

    /// Page key → file name in the folder. Observed, so a snapshot that
    /// arrives later appears on its own.
    private(set) var files: [String: String] = [:]
    @ObservationIgnored private var order: [String] = []
    private let cache = NSCache<NSString, UIImage>()

    private static let indexKey = "poyolu.pageShots.v1"
    private static let limit = 300

    private let folder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let folder = caches.appendingPathComponent("PageShots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    init() {
        cache.countLimit = 60
        if let saved = UserDefaults.standard.array(forKey: Self.indexKey) as? [[String]] {
            for pair in saved where pair.count == 2 {
                files[pair[0]] = pair[1]
                order.append(pair[0])
            }
        }
        // Build 22 saved pages' share pictures instead; they're replaced by
        // real snapshots.
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "poyolu.leadImages.v1") != nil {
            defaults.removeObject(forKey: "poyolu.leadImages.v1")
            defaults.removeObject(forKey: "poyolu.pagePictures")
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            try? FileManager.default.removeItem(at: caches.appendingPathComponent("LeadImages", isDirectory: true))
        }
    }

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// The same page, whatever its #fragment.
    static func key(for page: URL, profileID: UUID? = nil) -> String {
        var components = URLComponents(url: page, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return (profileID.map { $0.uuidString + "|" } ?? "") + (components?.string ?? page.absoluteString)
    }

    func hasShot(for page: URL?) -> Bool {
        guard isEnabled, let page else { return false }
        return files[Self.key(for: page)] != nil
    }

    /// The saved snapshot of a page, if there is one.
    func image(for page: URL?, profileID: UUID? = nil) -> UIImage? {
        guard isEnabled, let page, let name = files[Self.key(for: page, profileID: profileID)] else { return nil }
        if let cached = cache.object(forKey: name as NSString) { return cached }
        guard let image = Self.load(folder.appendingPathComponent(name)) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    /// The longest side, in pixels, a saved picture is kept at. The cards
    /// that show these are at most about 200 points wide (600 pixels), so
    /// this is still sharper than the screen. Full-size snapshots were
    /// 1800 pixels wide: about 28 MB each once decoded, which made the tab
    /// grid stutter as it decoded them and used hundreds of MB.
    nonisolated static let maxPixelSize = 1400

    /// Reads a saved picture already decoded (and scaled down, for pictures
    /// saved full size by earlier builds), so drawing it doesn't decode a
    /// JPEG on the main thread.
    nonisolated static func load(_ url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    /// Scales a fresh snapshot down to `maxPixelSize`.
    nonisolated static func shrink(_ image: UIImage) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixels.width, pixels.height)
        guard longest > CGFloat(maxPixelSize) else { return image }
        let factor = CGFloat(maxPixelSize) / longest
        let target = CGSize(width: (pixels.width * factor).rounded(), height: (pixels.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// Loads the pictures of pages about to be shown (the open tabs) in the
    /// background, so the tab grid finds them ready.
    func prefetch(_ pages: [URL]) {
        guard isEnabled else { return }
        let wanted = pages.compactMap { page -> (String, URL)? in
            guard let name = files[Self.key(for: page)], self.cache.object(forKey: name as NSString) == nil else { return nil }
            return (name, folder.appendingPathComponent(name))
        }
        guard !wanted.isEmpty else { return }
        let cache = cache
        Task.detached(priority: .utility) {
            for (name, url) in wanted.prefix(40) where cache.object(forKey: name as NSString) == nil {
                if let image = PageShots.load(url) { cache.setObject(image, forKey: name as NSString) }
            }
        }
    }

    /// Saves a snapshot of a page (replacing an older one).
    func save(_ image: UIImage, for page: URL, profileID: UUID? = nil) {
        guard isEnabled else { return }
        let key = Self.key(for: page, profileID: profileID)
        let name = Self.fileName(for: key)
        let destination = folder.appendingPathComponent(name)
        let cache = cache
        Task.detached(priority: .utility) {
            let small = PageShots.shrink(image)
            cache.setObject(small, forKey: name as NSString)
            let saved = small.jpegData(compressionQuality: 0.78).map { (try? $0.write(to: destination, options: .atomic)) != nil } ?? false
            await MainActor.run {
                PageShots.shared.finish(key: key, name: name, saved: saved)
            }
        }
    }

    private func finish(key: String, name: String, saved: Bool) {
        guard saved, isEnabled else { return }
        files[key] = name
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > Self.limit {
            let old = order.removeFirst()
            if let oldName = files.removeValue(forKey: old) {
                cache.removeObject(forKey: oldName as NSString)
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(oldName))
            }
        }
        saveIndex()
    }

    /// Forgets every snapshot (with history, or when the setting is turned off).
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
}

/// A page's picture filling its frame, from the top: its saved snapshot,
/// else the live picture of the open tab, else a plain dark tile with the
/// site's name. The caller sets the frame; the picture is clipped to it.
struct PagePicture: View {
    let url: URL?
    var snapshot: UIImage? = nil
    var profileID: UUID? = nil
    var isPrivate = false

    var body: some View {
        let shot = isPrivate ? snapshot : (PageShots.shared.image(for: url, profileID: profileID) ?? snapshot)
        Color(white: 0.13)
            .overlay(alignment: .top) {
                if let shot {
                    Image(uiImage: shot)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                } else {
                    Text(AddressResolver.displayHost(for: url))
                        .scaledFont(13, weight: .semibold, relativeTo: .footnote)
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipped()
            .animation(.poyoluFade, value: shot != nil)
            .accessibilityHidden(true)
    }
}
