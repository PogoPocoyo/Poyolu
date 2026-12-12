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
        case .teal: return (c(0x2c8a83), c(0xcdb68a), c(0x5d7a74))
        case .indigo: return (c(0x3046b8), c(0xa3b3da), c(0x4c527a))
        case .noir: return (c(0x5b5664), c(0xcbc2d4), c(0x45404c))
        case .moss: return (c(0x6c8a3a), c(0xd4ca8c), c(0x43604c))
        case .faded: return (c(0x8f7076), c(0xded0d0), c(0x6b5d60))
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
                HazeBackdrop(colors: hazeColors, drift: drift)
            }
        }
        .overlay { if grain { FilmGrain() } }
        .clipped()
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// The most recent page's colour, or the chosen palette.
    private var hazeColors: (UIColor, UIColor, UIColor) {
        let fixed = (HazePalette(rawValue: palette) ?? .amber).colors
        guard followTab else { return fixed }
        let selected = model.selectedTab.map { [$0] } ?? []
        for tab in selected + model.sectionTabs.reversed() {
            if let color = model.webTab(for: tab.id)?.siteColor, !color.isNearlyWhiteOrBlack {
                return StartBackdrop.colors(from: color)
            }
        }
        return fixed
    }

    /// A palette from one page colour: the colour, a pale light, a dim streak.
    static func colors(from color: UIColor) -> (UIColor, UIColor, UIColor) {
        (color, color.mixed(with: UIColor(red: 0.86, green: 0.82, blue: 0.76, alpha: 1), amount: 0.65),
         color.mixed(with: UIColor(white: 0.35, alpha: 1), amount: 0.45))
    }
}

/// White at the top, fading to black, like a spotlight from above:
/// an ellipse 135% of the width by 72% of the height, centred just above
/// the screen.
struct SpotlightBackdrop: View {
    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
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
                    center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                    .frame(width: w * 1.35 * 2, height: h * 0.72 * 2)
                    .position(x: w / 2, y: -h * 0.1)
            }
            .frame(width: w, height: h)
            .clipped()
        }
    }
}

/// Soft blurred light drifting slowly, with dark edges: four blurred
/// ellipses (the main colour low on the left, the pale light top right, a
/// diagonal streak, and a dark mass bottom right) under a vignette. Laid
/// out on the mockup's 390 x 844 screen and scaled to fit.
struct HazeBackdrop: View {
    let colors: (UIColor, UIColor, UIColor)
    var drift = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var t1 = false
    @State private var t2 = false
    @State private var t3 = false

    var body: some View {
        GeometryReader { proxy in
            let sx = proxy.size.width / 390, sy = proxy.size.height / 844
            let k = min(sx, sy)
            let (main, pale, streak) = colors
            ZStack(alignment: .topLeading) {
                Color(red: 0.071, green: 0.063, blue: 0.055)
                blob(Color(uiColor: main), x: -150, y: 250, w: 450, h: 560, blur: 72, opacity: 0.85, sx: sx, sy: sy, k: k,
                     scale: CGSize(width: t1 ? 1.12 : 1, height: t1 ? 1.12 : 1),
                     shift: CGSize(width: t1 ? 46 : 0, height: t1 ? -38 : 0))
                blob(Color(uiColor: pale), x: 120, y: -90, w: 380, h: 400, blur: 70, opacity: 0.78, sx: sx, sy: sy, k: k,
                     scale: CGSize(width: t2 ? 0.9 : 1, height: t2 ? 0.9 : 1),
                     shift: CGSize(width: t2 ? -52 : 0, height: t2 ? 40 : 0))
                blob(Color(uiColor: streak), x: 120, y: -160, w: 150, h: 760, blur: 46, opacity: 0.42, sx: sx, sy: sy, k: k,
                     scale: CGSize(width: t3 ? 1.3 : 1, height: 1),
                     shift: CGSize(width: t3 ? 30 : 0, height: t3 ? 60 : 0), angle: 35)
                blob(Color(white: 0.02), x: 90, y: 484, w: 470, h: 560, blur: 60, opacity: 0.82, sx: sx, sy: sy, k: k,
                     scale: CGSize(width: t2 ? 0.9 : 1, height: t2 ? 0.9 : 1),
                     shift: CGSize(width: t2 ? -52 : 0, height: t2 ? 40 : 0))
                // Dark edges: clear in the middle, 78% black at the rim.
                EllipticalGradient(stops: [.init(color: .clear, location: 0),
                                           .init(color: .clear, location: 0.42),
                                           .init(color: .black.opacity(0.78), location: 1)],
                                   center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                    .frame(width: proxy.size.width * 2.4, height: proxy.size.height * 1.8)
                    .position(x: proxy.size.width * 0.42, y: proxy.size.height * 0.4)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .animation(.easeInOut(duration: 1.1), value: main)
            .animation(.easeInOut(duration: 1.1), value: pale)
        }
        .onAppear(perform: startDrift)
        .onChange(of: drift) { _, _ in startDrift() }
    }

    private func startDrift() {
        guard drift, !reduceMotion else {
            withAnimation(.easeInOut(duration: 0.6)) { t1 = false; t2 = false; t3 = false }
            return
        }
        withAnimation(.easeInOut(duration: 16).repeatForever(autoreverses: true)) { t1 = true }
        withAnimation(.easeInOut(duration: 21).repeatForever(autoreverses: true)) { t2 = true }
        withAnimation(.easeInOut(duration: 18).repeatForever(autoreverses: true)) { t3 = true }
    }

    private func blob(_ color: Color, x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, blur: CGFloat,
                      opacity: Double, sx: CGFloat, sy: CGFloat, k: CGFloat,
                      scale: CGSize, shift: CGSize, angle: Double = 0) -> some View {
        Ellipse()
            .fill(color)
            .frame(width: w * sx, height: h * sy)
            .scaleEffect(scale)
            .offset(x: shift.width * sx, y: shift.height * sy)
            .rotationEffect(.degrees(angle))
            .blur(radius: blur * k)
            .opacity(opacity)
            .position(x: (x + w / 2) * sx, y: (y + h / 2) * sy)
    }
}

/// Fine, flickering film grain: a grey noise tile laid over the colours
/// (overlay blend), jumping to a new place ten times a second.
struct FilmGrain: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let tile: UIImage = {
        let side = 192
        var pixels = [UInt8](repeating: 0, count: side * side)
        var seed: UInt32 = 0x9E37_79B9
        for index in pixels.indices {
            seed ^= seed << 13
            seed ^= seed >> 17
            seed ^= seed << 5
            pixels[index] = UInt8(truncatingIfNeeded: 30 + Int(seed % 196))
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: side,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        return UIImage(cgImage: image, scale: 3, orientation: .up)
    }()
    private static let jumps: [CGSize] = [.zero, CGSize(width: -37, height: 22), CGSize(width: 19, height: -41),
                                          CGSize(width: -11, height: 47), CGSize(width: 43, height: 9)]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let step = reduceMotion ? 0 : Int(context.date.timeIntervalSinceReferenceDate * 10) % Self.jumps.count
            Rectangle()
                .fill(ImagePaint(image: Image(uiImage: Self.tile)))
                .padding(-60)
                .offset(Self.jumps[step])
        }
        .blendMode(.overlay)
        .opacity(0.55)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
