import SwiftUI
import UIKit

/// How the start page looks, chosen in Settings > Customize.
enum StartBackground: String, CaseIterable, Identifiable {
    /// Soft blurred light with film grain and dark edges, tinted by the
    /// current tab.
    case haze
    /// White light from the top, fading to black.
    case spotlight

    var id: String { rawValue }
    var title: String {
        switch self {
        case .haze: "Haze"
        case .spotlight: "Spotlight"
        }
    }
}

/// Colours the Haze can use when it doesn't follow the current tab.
enum HazePalette: String, CaseIterable, Identifiable {
    case amber, teal, indigo, noir, moss, faded

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// The main light, a paler light and a shadow tone.
    var colors: (UIColor, UIColor, UIColor) {
        func c(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                    blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
        switch self {
        case .amber: return (c(0xa5783f), c(0xd6cbbb), c(0x8a7c6c))
        case .teal: return (c(0x2c8a83), c(0xbfd8d2), c(0x5d7f7a))
        case .indigo: return (c(0x3046b8), c(0xc4c8e8), c(0x5a5f8c))
        case .noir: return (c(0x5b5664), c(0xc9c5cf), c(0x3e3a45))
        case .moss: return (c(0x6c8a3a), c(0xd2d8bf), c(0x5f6b4a))
        case .faded: return (c(0x8f7076), c(0xdccdcf), c(0x6f5d61))
        }
    }
}

/// The start page's settings, kept in user defaults.
enum StartLook {
    static let backgroundKey = "poyolu.start.background"
    static let followTabKey = "poyolu.start.followTab"
    static let paletteKey = "poyolu.start.palette"
    static let grainKey = "poyolu.start.grain"
    static let driftKey = "poyolu.start.drift"
    static let welcomeKey = "poyolu.start.welcome"
    /// The strip of open tabs is off until turned on in Customize.
    static let tabsStripKey = "poyolu.start.tabsStrip"
}

/// The start page's background: Haze or Spotlight.
struct StartBackdrop: View {
    @Environment(BrowserModel.self) private var model
    @AppStorage(StartLook.backgroundKey) private var background = StartBackground.haze.rawValue
    @AppStorage(StartLook.followTabKey) private var followTab = true
    @AppStorage(StartLook.paletteKey) private var palette = HazePalette.amber.rawValue
    @AppStorage(StartLook.grainKey) private var grain = true
    @AppStorage(StartLook.driftKey) private var drift = true

    var body: some View {
        Group {
            if background == StartBackground.spotlight.rawValue {
                SpotlightBackdrop()
            } else {
                HazeBackdrop(colors: hazeColors, grain: grain, drift: drift)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// The most recent page's colour, or the chosen palette.
    private var hazeColors: (UIColor, UIColor, UIColor) {
        let fixed = (HazePalette(rawValue: palette) ?? .amber).colors
        guard followTab else { return fixed }
        for tab in model.sectionTabs.reversed() {
            if let color = model.webTab(for: tab.id)?.siteColor, !color.isNearlyWhiteOrBlack {
                return (color, color.mixed(with: .white, amount: 0.62), color.mixed(with: .black, amount: 0.35))
            }
        }
        return fixed
    }
}

/// White at the top, fading to black, like a spotlight from above.
struct SpotlightBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                Color.black
                EllipticalGradient(
                    stops: [
                        .init(color: .white, location: 0),
                        .init(color: Color(white: 0.894), location: 0.13),
                        .init(color: Color(white: 0.604), location: 0.28),
                        .init(color: Color(white: 0.22), location: 0.48),
                        .init(color: Color(white: 0.043), location: 0.70),
                        .init(color: .black, location: 1),
                    ],
                    center: UnitPoint(x: 0.5, y: -0.1),
                    startRadiusFraction: 0,
                    endRadiusFraction: 1)
                    .frame(width: size.width * 1.35, height: size.height * 1.44)
                    .position(x: size.width / 2, y: size.height * 0.62)
            }
        }
    }
}

/// Soft blurred warm light drifting slowly, with film grain and dark edges.
struct HazeBackdrop: View {
    let colors: (UIColor, UIColor, UIColor)
    var grain = true
    var drift = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moved = false

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let (main, pale, shadow) = colors
            ZStack {
                Color(red: 0.07, green: 0.06, blue: 0.055)
                blob(Color(uiColor: shadow), width: w * 1.3, height: h * 0.7)
                    .offset(x: moved ? -w * 0.08 : w * 0.06, y: moved ? h * 0.22 : h * 0.28)
                blob(Color(uiColor: main), width: w * 1.1, height: h * 0.55)
                    .offset(x: moved ? w * 0.1 : -w * 0.05, y: moved ? -h * 0.04 : h * 0.04)
                blob(Color(uiColor: pale), width: w * 0.75, height: h * 0.32)
                    .offset(x: moved ? -w * 0.12 : w * 0.04, y: moved ? -h * 0.2 : -h * 0.12)
                    .opacity(0.85)
                blob(Color(uiColor: main).opacity(0.8), width: w * 0.6, height: h * 0.3)
                    .offset(x: moved ? w * 0.22 : w * 0.3, y: moved ? h * 0.12 : h * 0.02)
                if grain {
                    FilmGrain().blendMode(.overlay).opacity(0.55)
                }
                // Dark edges.
                RadialGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.85)],
                               center: .center, startRadius: min(w, h) * 0.3, endRadius: max(w, h) * 0.75)
            }
            .frame(width: w, height: h)
            .clipped()
            .animation(.poyoluFade, value: main)
        }
        .onAppear {
            guard drift, !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { moved = true }
        }
    }

    private func blob(_ color: Color, width: CGFloat, height: CGFloat) -> some View {
        Ellipse()
            .fill(color)
            .frame(width: width, height: height)
            .blur(radius: 70)
    }
}

/// A fine tiled noise texture, made once.
struct FilmGrain: View {
    private static let tile: UIImage = {
        let side = 160
        var pixels = [UInt8](repeating: 0, count: side * side)
        var seed: UInt32 = 0x9E37_79B9
        for index in pixels.indices {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            pixels[index] = UInt8(truncatingIfNeeded: 40 + Int(seed % 176))
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: image, scale: 2, orientation: .up)
    }()

    var body: some View {
        Rectangle()
            .fill(ImagePaint(image: Image(uiImage: Self.tile)))
            .allowsHitTesting(false)
    }
}

extension UIColor {
    /// Blends toward another colour by a fraction.
    func mixed(with other: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        guard getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
              other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return self }
        let t = min(1, max(0, amount))
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }

    /// Plain white or black pages make a dull haze: they fall back to the palette.
    var isNearlyWhiteOrBlack: Bool {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return true }
        return s < 0.12 || b < 0.12
    }
}
