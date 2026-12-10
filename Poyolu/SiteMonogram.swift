import PoyoluCore
import SwiftUI

/// A coloured letter tile for a site. Poyolu draws these locally instead of
/// fetching favicons, so showing Essentials never contacts a website.
struct SiteMonogram: View {
    let title: String
    let url: URL?
    var size: CGFloat = 56

    static func letter(title: String, url: URL?) -> String {
        let host = AddressResolver.displayHost(for: url)
        let source = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? host : title
        return source.first.map { String($0).uppercased() } ?? "•"
    }

    static func color(for url: URL?) -> Color {
        let host = AddressResolver.displayHost(for: url)
        // A stable hash (String.hashValue changes between launches).
        let hash = host.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.45, brightness: 0.78)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Self.color(for: url).gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(Self.letter(title: title, url: url))
                    .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

/// The redesign's site mark: a letter on a glass disc, faintly tinted with
/// the site's colour.
struct GlassMonogram: View {
    let title: String
    let url: URL?
    var size: CGFloat = 60

    var body: some View {
        Text(SiteMonogram.letter(title: title, url: url))
            .font(.system(size: size * 0.36, weight: .medium))
            .foregroundStyle(Theme.ink)
            .frame(width: size, height: size)
            .glassSurface(Circle(), tint: SiteMonogram.color(for: url).opacity(0.35))
            .accessibilityHidden(true)
    }
}
