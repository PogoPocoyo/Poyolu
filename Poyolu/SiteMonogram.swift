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

/// The glass redesign's site mark: a glossy rounded tile in the site's
/// colour, lit from the top, with its initial in white.
struct GlassTile: View {
    let title: String
    let url: URL?
    var size: CGFloat = 56

    var body: some View {
        let tone = SiteMonogram.color(for: url)
        let shape = RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
        shape
            .fill(Color.black.opacity(0.35))
            .overlay { shape.fill(LinearGradient(colors: [tone, tone.opacity(0.7)], startPoint: .top, endPoint: .bottom)) }
            .overlay {
                shape.fill(LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0)],
                                          startPoint: .top, endPoint: .center))
            }
            .overlay { shape.stroke(.white.opacity(0.35), lineWidth: 0.8) }
            .overlay {
                Text(SiteMonogram.letter(title: title, url: url))
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.25), radius: 8, y: 5)
            .accessibilityHidden(true)
    }
}
