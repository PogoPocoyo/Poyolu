import CryptoKit
import Foundation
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
    static func key(for page: URL) -> String {
        var components = URLComponents(url: page, resolvingAgainstBaseURL: false)
        components?.fragment = nil
        return components?.string ?? page.absoluteString
    }

    func hasShot(for page: URL?) -> Bool {
        guard isEnabled, let page else { return false }
        return files[Self.key(for: page)] != nil
    }

    /// The saved snapshot of a page, if there is one.
    func image(for page: URL?) -> UIImage? {
        guard isEnabled, let page, let name = files[Self.key(for: page)] else { return nil }
        if let cached = cache.object(forKey: name as NSString) { return cached }
        guard let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    /// Saves a snapshot of a page (replacing an older one).
    func save(_ image: UIImage, for page: URL) {
        guard isEnabled else { return }
        let key = Self.key(for: page)
        let name = Self.fileName(for: key)
        let destination = folder.appendingPathComponent(name)
        cache.setObject(image, forKey: name as NSString)
        Task.detached(priority: .utility) {
            let saved = image.jpegData(compressionQuality: 0.78).map { (try? $0.write(to: destination, options: .atomic)) != nil } ?? false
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

    var body: some View {
        let shot = PageShots.shared.image(for: url) ?? snapshot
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
