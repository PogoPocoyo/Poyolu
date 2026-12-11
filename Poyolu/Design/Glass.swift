import SwiftUI

/// The material Poyolu draws its bars, cards and buttons with.
enum PoyoluMaterial: String, CaseIterable, Identifiable {
    /// Glassmorphism: frosted panes with a bright rim and a sheen, the
    /// default since the glass redesign.
    case glassmorphism
    case liquidGlass
    case frosted

    static let storageKey = "poyolu.material"
    static let standard = PoyoluMaterial.glassmorphism
    var id: String { rawValue }
    var title: String {
        switch self {
        case .glassmorphism: "Glass"
        case .liquidGlass: "Liquid Glass"
        case .frosted: "Frosted"
        }
    }

    /// Moves everyone to the glass redesign once, whatever material they
    /// had before. After that their own choice in Settings sticks.
    static func adoptGlassRedesign(_ defaults: UserDefaults = .standard) {
        let key = "poyolu.glassRedesignAdopted"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(PoyoluMaterial.glassmorphism.rawValue, forKey: storageKey)
        defaults.set(PoyoluBackdrop.scene.rawValue, forKey: PoyoluBackdrop.storageKey)
        defaults.set(true, forKey: key)
    }
}

/// What Poyolu draws behind its own screens (start page, tabs, search).
enum PoyoluBackdrop: String, CaseIterable, Identifiable {
    /// A painted lake at dusk, for the glass to sit on.
    case scene
    /// The current page's colours, blurred and drifting.
    case pageColors

    static let storageKey = "poyolu.backdrop"
    static let standard = PoyoluBackdrop.scene
    var id: String { rawValue }
    var title: String {
        switch self {
        case .scene: "Dusk Lake"
        case .pageColors: "Page Colors"
        }
    }
}

/// Colours and type of the redesign.
enum Theme {
    /// Warm white for text on the drifting backgrounds.
    static let ink = Color(red: 0.957, green: 0.937, blue: 0.902)
    static let inkSecondary = Color(red: 0.957, green: 0.937, blue: 0.902).opacity(0.74)
    /// The light pill used for the main action on a screen.
    static let sand = Color(red: 0.957, green: 0.937, blue: 0.902)
    static let sandInk = Color(red: 0.14, green: 0.125, blue: 0.106)
    static let privateTint = Color(red: 0.55, green: 0.42, blue: 0.78)

}

/// A system font at a designed size that still follows the reader's text
/// size setting (Dynamic Type), scaling like the matching text style. At
/// the default setting it is exactly the designed size.
private struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let design: Font.Design
    let monospacedDigits: Bool

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, monospacedDigits: Bool, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
        self.monospacedDigits = monospacedDigits
    }

    func body(content: Content) -> some View {
        let font = Font.system(size: size, weight: weight, design: design)
        return content.font(monospacedDigits ? font.monospacedDigit() : font)
    }
}

extension View {
    /// See `ScaledFont`.
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                    monospacedDigits: Bool = false, relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design, monospacedDigits: monospacedDigits,
                            relativeTo: style))
    }

    /// The big light display type of Poyolu's own screens.
    func displayFont(_ size: CGFloat, weight: Font.Weight = .light) -> some View {
        scaledFont(size, weight: weight, relativeTo: .largeTitle)
    }
}

/// Springs used across the app, so motion feels like one family.
extension Animation {
    /// Bars and buttons morphing.
    static let poyoluMorph = Animation.spring(response: 0.42, dampingFraction: 0.82)
    /// Cards landing.
    static let poyoluLand = Animation.spring(response: 0.55, dampingFraction: 0.72)
    /// Screens receding and returning.
    static let poyoluRecede = Animation.spring(response: 0.5, dampingFraction: 0.86)
}

/// A surface in the chosen material. Liquid Glass needs iOS 26; older
/// systems, and the Frosted setting, get a frosted material with a fine rim.
private struct GlassSurface<S: Shape>: ViewModifier {
    @AppStorage(PoyoluMaterial.storageKey) private var material = PoyoluMaterial.standard.rawValue
    @Environment(\.colorScheme) private var colorScheme
    let shape: S
    var tint: Color?
    var interactive: Bool
    var dark: Bool
    var clear: Bool = false

    func body(content: Content) -> some View {
        if material == PoyoluMaterial.glassmorphism.rawValue {
            glassTheme(content)
        } else {
            systemGlass(content)
        }
    }

    /// The Glass theme. On iOS 26 it's Apple's Liquid Glass in its clear
    /// variant (the most see-through, so the page or scene refracts through
    /// it), with a bright specular rim and a soft lift; dark panes use
    /// regular Liquid Glass dimmed, so white text reads on them. Before
    /// iOS 26, frosted glassmorphism.
    @ViewBuilder private func glassTheme(_ content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(themeGlass, in: shape)
                .overlay {
                    shape.stroke(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.05), .white.opacity(0.22)],
                                                startPoint: .topLeading, endPoint: .bottomTrailing),
                                 lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        } else {
            glassmorphic(content)
        }
    }

    @available(iOS 26.0, *)
    private var themeGlass: Glass {
        let glass: Glass
        if let tint {
            glass = Glass.clear.tint(tint)
        } else if dark {
            glass = Glass.regular.tint(Color.black.opacity(0.3))
        } else {
            glass = Glass.clear
        }
        return interactive ? glass.interactive() : glass
    }

    @ViewBuilder private func systemGlass(_ content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if material == PoyoluMaterial.liquidGlass.rawValue {
                content.glassEffect(glass, in: shape)
            } else {
                frosted(content)
            }
        } else {
            frosted(content)
        }
    }

    @available(iOS 26.0, *)
    private var glass: Glass {
        var glass = clear ? Glass.clear : Glass.regular
        if let tint {
            glass = glass.tint(tint)
        } else if dark {
            glass = glass.tint(Color.black.opacity(0.28))
        }
        return interactive ? glass.interactive() : glass
    }

    /// Glassmorphism: a pane of frosted glass. The blur comes from the
    /// system material; a white sheen falls from the top edge, a bright rim
    /// catches the light on the upper left, and a soft shadow lifts it.
    /// Dark panes (over Poyolu's own backdrops) use the dark material so
    /// white text reads on them in light mode too.
    private func glassmorphic(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                        .environment(\.colorScheme, dark ? .dark : colorScheme)
                        .opacity(clear ? 0.6 : 1)
                    if let tint {
                        shape.fill(tint.opacity(0.55))
                    } else if dark {
                        shape.fill(Color.black.opacity(0.12))
                    }
                    shape.fill(LinearGradient(colors: [.white.opacity(dark ? 0.16 : 0.24), .white.opacity(0.03)],
                                              startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay {
                shape.stroke(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.1), .white.opacity(0.28)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing),
                             lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.22), radius: 20, y: 10)
    }

    private func frosted(_ content: Content) -> some View {
        content
            .background {
                shape.fill(.ultraThinMaterial).opacity(clear ? 0.55 : 1)
                    .overlay(shape.fill((tint ?? (dark ? Color.black.opacity(0.25) : Color.clear)).opacity(0.6)))
            }
            .overlay {
                shape.strokeBorderCompat(
                    LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.05), .white.opacity(0.18)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
    }
}

private extension Shape {
    func strokeBorderCompat<Style: ShapeStyle>(_ style: Style) -> some View {
        stroke(style, lineWidth: 0.8)
    }
}

extension View {
    /// Puts this view on a surface of the chosen material.
    func glassSurface<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = true, dark: Bool = false,
                                clear: Bool = false) -> some View {
        modifier(GlassSurface(shape: shape, tint: tint, interactive: interactive, dark: dark, clear: clear))
    }

    /// A round glass button face.
    func glassCircle(_ size: CGFloat = 50, tint: Color? = nil) -> some View {
        frame(width: size, height: size)
            .contentShape(Circle())
            .glassSurface(Circle(), tint: tint)
    }
}

/// Groups glass shapes so Liquid Glass can melt them into each other as
/// they move (on iOS 26; a plain container before).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Buttons that sink and soften when pressed.
struct SinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Appears by condensing out of a blur, like breath on glass clearing.
struct CondenseModifier: ViewModifier {
    let amount: Double
    func body(content: Content) -> some View {
        content
            .blur(radius: 14 * amount)
            .scaleEffect(1 - 0.12 * amount)
            .opacity(1 - amount)
    }
}

extension AnyTransition {
    static var condense: AnyTransition {
        .modifier(active: CondenseModifier(amount: 1), identity: CondenseModifier(amount: 0))
    }
}

/// Cards and tiles fall into place one after another, tipping forward as
/// they land.
struct CascadeModifier: ViewModifier {
    let index: Int
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || reduceMotion ? 0 : 60)
            .rotation3DEffect(.degrees(visible || reduceMotion ? 0 : 38), axis: (x: 1, y: 0, z: 0),
                              anchor: .bottom, perspective: 0.7)
            .blur(radius: visible ? 0 : 8)
            .animation(reduceMotion ? .easeOut(duration: 0.2)
                       : .poyoluLand.delay(Double(min(index, 12)) * 0.045), value: visible)
    }
}

extension View {
    func cascade(_ index: Int, visible: Bool) -> some View {
        modifier(CascadeModifier(index: index, visible: visible))
    }
}

/// The button that closes a sheet. On iOS 26 it's the system's round glass
/// close button, as in Apple's own apps; before, the usual "Done".
struct SheetDoneButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26.0, *) {
            Button(role: .close, action: action) {
                Label("Done", systemImage: "xmark")
            }
        } else {
            Button("Done", action: action)
                .fontWeight(.semibold)
        }
    }
}
