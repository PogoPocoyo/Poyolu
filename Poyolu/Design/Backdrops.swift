import MetalKit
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
    /// False while something opaque (a page) covers the whole background:
    /// the drift and the grain stop drawing then, as nobody can see them.
    var active = true
    /// A tab group to take the colour of (the tab grid's group on show),
    /// instead of the current tab's group.
    var group: UUID? = nil
    /// Show the Private look even though the current tab is a normal one
    /// (the tab grid showing its Private tabs).
    var forcePrivate = false

    var body: some View {
        let isPrivate = model.selectedMode == .private || forcePrivate
        Group {
            if background == StartBackground.spotlight.rawValue && !isPrivate {
                SpotlightBackdrop()
            } else {
                // One drift for normal and Private, so switching to Private
                // never shows the old colours fading out: its output turns
                // black and white at once (the picture then eases to grey).
                HazeBackdrop(colors: isPrivate ? Self.privateColors : hazeColors, drift: drift, active: active,
                             monochrome: isPrivate)
                    .overlay(Color.black.opacity(isPrivate ? 0.35 : 0))
            }
        }
        .transaction { $0.animation = nil }
        .overlay { if grain { FilmGrain(active: active) } }
        .clipped()
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// Private: the same drift, drained of colour, dark and dull.
    static let privateColors = (UIColor(white: 0.30, alpha: 1), UIColor(white: 0.40, alpha: 1),
                                UIColor(white: 0.14, alpha: 1))

    /// The tab group's chosen colour, the most recent page's colour, or the
    /// chosen palette.
    private var hazeColors: (UIColor, UIColor, UIColor) {
        let fixed = (HazePalette(rawValue: palette) ?? .amber).colors
        // The tab grid showing another group: that group's own colour, or
        // the chosen palette when it has none (not some other page's colours).
        if let group, !(model.selectedMode == .normal && group == model.spaces.currentID) {
            if let space = model.spaces.space(group), space.tinted == true {
                return StartBackdrop.colors(from: UIColor(hue: space.hue / 360, saturation: 0.62,
                                                          brightness: 0.72, alpha: 1))
            }
            return fixed
        }
        // A tab group with a chosen colour tints the Haze.
        if model.selectedMode == .normal, let space = model.spaces.space(model.spaces.currentID),
           space.tinted == true {
            return StartBackdrop.colors(from: UIColor(hue: space.hue / 360, saturation: 0.62,
                                                      brightness: 0.72, alpha: 1))
        }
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

/// Haze: soft warm light drifting slowly, with dark edges. The mockup's
/// shapes are drawn once into a small picture, which Spicy Lyrics' cover
/// drift (Kawarp) blurs and warps edge to edge, the warp kept the same in
/// every direction so nothing looks stretched on a tall screen.
struct HazeBackdrop: View {
    let colors: (UIColor, UIColor, UIColor)
    var drift = true
    var active = true
    var monochrome = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // Spicy Lyrics' dynamic cover drift (our MIT Kawarp port),
                // fed with the Haze picture instead of an album cover.
                DriftBackground(image: HazeArt.image(colors), isActive: active, still: !drift, warp: 0.7,
                                monochrome: monochrome)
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
        }
    }
}

/// The Haze picture the drift starts from: the mockup's four soft shapes on
/// a 390 x 844 screen (drawn at half size; the drift blurs them).
@MainActor
enum HazeArt {
    private static var cache: [String: UIImage] = [:]

    static func image(_ colors: (UIColor, UIColor, UIColor)) -> UIImage {
        let key = [colors.0, colors.1, colors.2].map(\.description).joined(separator: "|")
        if let cached = cache[key] { return cached }
        let size = CGSize(width: 195, height: 422)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 0.071, green: 0.063, blue: 0.055, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            func blob(_ color: UIColor, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                      _ alpha: CGFloat, angle: CGFloat = 0) {
                let rect = CGRect(x: x / 2, y: y / 2, width: w / 2, height: h / 2)
                cg.saveGState()
                cg.translateBy(x: rect.midX, y: rect.midY)
                cg.rotate(by: angle * .pi / 180)
                color.withAlphaComponent(alpha).setFill()
                cg.fillEllipse(in: CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height))
                cg.restoreGState()
            }
            blob(colors.0, -150, 250, 450, 560, 0.85)
            blob(colors.1, 120, -90, 380, 400, 0.78)
            blob(colors.2, 120, -160, 150, 760, 0.42, angle: 35)
            blob(UIColor(white: 0.02, alpha: 1), 90, 484, 470, 560, 0.82)
        }
        if cache.count > 24 { cache.removeAll() }
        cache[key] = image
        return image
    }
}

/// Film grain that never repeats: every pixel gets a fresh random value
/// every frame (a PCG hash of its position and a new random seed), drawn
/// by the GPU as light and dark specks over whatever is below.
struct FilmGrain: View {
    var active = true

    var body: some View {
        GrainView(active: active)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct GrainView: UIViewRepresentable {
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.poyoluLowPower) private var lowPower

    func makeCoordinator() -> GrainRenderer? { GrainRenderer.make() }

    func makeUIView(context: Context) -> UIView {
        guard let renderer = context.coordinator else { return UIView() }
        let view = MTKView(frame: .zero, device: renderer.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.isOpaque = false
        view.layer.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        // Each speck is about two device pixels, like fine film grain.
        view.contentScaleFactor = 1.5
        view.isPaused = true
        view.preferredFramesPerSecond = 24
        view.isUserInteractionEnabled = false
        view.delegate = renderer
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let view = view as? MTKView else { return }
        let visible = active && scenePhase == .active
        let paused = !visible || lowPower || reduceMotion
        let changed = view.isPaused != paused
        if changed { view.isPaused = paused }
        if view.enableSetNeedsDisplay != paused { view.enableSetNeedsDisplay = paused }
        // Keep one static grain texture. SwiftUI updates (such as every
        // character in the address bar) must not request a new Metal frame.
        if visible && paused && (changed || context.coordinator?.hasDrawn == false) { view.setNeedsDisplay() }
    }

    static func dismantleUIView(_ view: UIView, coordinator: GrainRenderer?) {
        (view as? MTKView)?.isPaused = true
    }
}

final class GrainRenderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private(set) var hasDrawn = false
    /// How strong the specks are.
    private static let strength: Float = 0.2

    nonisolated(unsafe) private static var shared: (MTLDevice, MTLCommandQueue, MTLRenderPipelineState)?

    static func make() -> GrainRenderer? {
        if shared == nil {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
                  let library = try? device.makeLibrary(source: shaderSource, options: nil) else { return nil }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "grain_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "grain_fragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
            shared = (device, queue, pipeline)
        }
        guard let (device, queue, pipeline) = shared else { return nil }
        return GrainRenderer(device: device, queue: queue, pipeline: pipeline)
    }

    private init(device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLRenderPipelineState) {
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        hasDrawn = true
        var uniforms = SIMD2<UInt32>(UInt32.random(in: 0...UInt32.max), 0)
        var strength = Self.strength
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 0)
        encoder.setFragmentBytes(&strength, length: MemoryLayout<Float>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VOut { float4 position [[position]]; };

    vertex VOut grain_vertex(uint vid [[vertex_id]]) {
        float2 p = float2(float((vid << 1) & 2), float(vid & 2));
        VOut out;
        out.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return out;
    }

    // PCG 3D hash (Jarzynski and Olano, 2020): no visible structure.
    uint3 pcg3d(uint3 v) {
        v = v * 1664525u + 1013904223u;
        v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
        v ^= v >> 16u;
        v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
        return v;
    }

    fragment float4 grain_fragment(VOut in [[stage_in]], constant uint2 &seed [[buffer(0)]],
                                   constant float &strength [[buffer(1)]]) {
        uint3 h = pcg3d(uint3(uint2(in.position.xy), seed.x));
        float a = float(h.x) * (1.0 / 4294967295.0);
        float b = float(h.y) * (1.0 / 4294967295.0);
        float g = a + b - 1.0;            // -1...1, most values near 0
        float alpha = abs(g) * strength;
        float3 tone = g > 0.0 ? float3(1.0) : float3(0.0);
        return float4(tone * alpha, alpha); // premultiplied
    }
    """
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
