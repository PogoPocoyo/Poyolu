import PoyoluCore
import SwiftUI

/// A coloured letter tile for a site. Poyolu draws these locally instead of
/// fetching favicons, so showing Essentials never contacts a website.
struct SiteMonogram: View {
    let title: String
    let url: URL?
    var size: CGFloat = 56

    private var letter: String {
        let host = AddressResolver.displayHost(for: url)
        let source = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? host : title
        return source.first.map { String($0).uppercased() } ?? "•"
    }

    private var color: Color {
        let host = AddressResolver.displayHost(for: url)
        // A stable hash (String.hashValue changes between launches).
        let hash = host.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.45, brightness: 0.78)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(letter)
                    .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}
