import SwiftUI

/// The glass redesign's backdrop: a lake at dusk, painted in a few flat
/// layers (sky, the sun's glow, two mountain ranges, the lake and the sun's
/// reflection). It's vector drawing, so it's sharp at any size and costs
/// nothing after the first frame. It's laid out on a 390 × 844 design and
/// scaled to fill, anchored at the bottom, so the horizon sits in the lower
/// half where the glass panels don't cover it.
struct DuskScene: View {
    var body: some View {
        Canvas { context, size in
            Self.paint(&context, size: size)
        }
        .background(Self.color(0x0E2233))
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private static let design = CGSize(width: 390, height: 844)

    static func color(_ hex: UInt32, _ opacity: Double = 1) -> Color {
        Color(red: Double((hex >> 16) & 0xFF) / 255,
              green: Double((hex >> 8) & 0xFF) / 255,
              blue: Double(hex & 0xFF) / 255)
            .opacity(opacity)
    }

    private static func polygon(_ points: [(CGFloat, CGFloat)]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: CGPoint(x: first.0, y: first.1))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.0, y: point.1))
        }
        path.closeSubpath()
        return path
    }

    private static func paint(_ context: inout GraphicsContext, size: CGSize) {
        let scale = max(size.width / design.width, size.height / design.height)
        context.translateBy(x: (size.width - design.width * scale) / 2,
                            y: size.height - design.height * scale)
        context.scaleBy(x: scale, y: scale)

        // Sky: night blue overhead, warming to apricot at the horizon.
        let sky = Gradient(stops: [
            .init(color: color(0x0E2233), location: 0),
            .init(color: color(0x2F5671), location: 0.38),
            .init(color: color(0xD9896B), location: 0.6),
            .init(color: color(0xF4C08C), location: 0.7),
        ])
        context.fill(Path(CGRect(origin: .zero, size: design)),
                     with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 0, y: design.height)))

        // The sun's glow, just above the far ridge.
        let sun = CGPoint(x: 268, y: 560)
        let glow = Gradient(stops: [
            .init(color: color(0xFFF1D2), location: 0),
            .init(color: color(0xFFD59C, 0.9), location: 0.35),
            .init(color: color(0xF4A47A, 0), location: 1),
        ])
        context.fill(Path(ellipseIn: CGRect(x: sun.x - 150, y: sun.y - 150, width: 300, height: 300)),
                     with: .radialGradient(glow, center: sun, startRadius: 0, endRadius: 150))

        // Far range, hazy; near range, darker.
        context.fill(polygon([(0, 560), (52, 512), (96, 540), (150, 470), (205, 530), (246, 500), (300, 548),
                              (352, 496), (390, 520), (390, 600), (0, 600)]),
                     with: .color(color(0x6C6F86, 0.75)))
        context.fill(polygon([(0, 586), (40, 548), (88, 575), (132, 528), (184, 590), (232, 560), (290, 600),
                              (340, 566), (390, 590), (390, 620), (0, 620)]),
                     with: .color(color(0x3A3F57)))

        // The lake, holding the sky's colour and fading to night.
        let lake = Gradient(stops: [
            .init(color: color(0xE59B78), location: 0),
            .init(color: color(0x7A5A63), location: 0.35),
            .init(color: color(0x121C2B), location: 1),
        ])
        context.fill(Path(CGRect(x: 0, y: 618, width: design.width, height: design.height - 618)),
                     with: .linearGradient(lake, startPoint: CGPoint(x: 0, y: 618),
                                           endPoint: CGPoint(x: 0, y: design.height)))

        // The near range mirrored in the water, and the sun's path on it.
        context.fill(polygon([(0, 620), (40, 660), (88, 632), (132, 690), (184, 618), (232, 648), (290, 620),
                              (340, 652), (390, 628), (390, 640), (0, 640)]),
                     with: .color(color(0x2A2F45, 0.55)))
        let glints: [(y: CGFloat, half: CGFloat, opacity: Double)] = [(650, 70, 0.55), (672, 48, 0.35), (694, 30, 0.22), (716, 18, 0.14)]
        for (y, half, opacity) in glints {
            context.fill(Path(ellipseIn: CGRect(x: sun.x - half, y: y - 3, width: half * 2, height: 6)),
                         with: .color(color(0xFFE3B8, opacity)))
        }
    }
}

#Preview {
    DuskScene()
}
