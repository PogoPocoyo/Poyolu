import SwiftUI
import UIKit

/// The Spotlight design's building blocks, measured from the approved
/// mockup: glass buttons, dark glass panels, grouped rows, switches,
/// segmented pickers and page headers.
typealias Spot = PoyoluTheme

enum PoyoluTheme {
    /// The full-page screens' background (Settings, Library).
    static let pageBackground = Color(red: 0.047, green: 0.047, blue: 0.055)
    /// Dark glass panels (menus, sheets, suggestions).
    static let darkGlass = Color.black.opacity(0.28)
    static let groupFill = Color.white.opacity(0.07)
    static let secondary = Color.white.opacity(0.70)
    static let label = Color.white.opacity(0.74)
    static let accent = Color(red: 0.353, green: 0.784, blue: 0.98)
    static let switchOn = Color(red: 0.204, green: 0.78, blue: 0.349)
    static let segmentOn = Color.white.opacity(0.2)
    static let motion = PoyoluMotion.page
    static let pillMotion = PoyoluMotion.pill
}

extension View {
    /// Liquid Glass for every control: Apple's regular glass, reacting to
    /// touch. One recipe everywhere, so bars, buttons and menus match.
    func spotGlass<S: Shape>(_ shape: S, tint: Color? = nil) -> some View {
        glassSurface(shape, tint: tint, interactive: true)
    }

    /// The same Liquid Glass for panels (menus, suggestions, sheets), only a
    /// little deeper so their text reads over any page.
    func spotDarkGlass<S: Shape>(_ shape: S) -> some View {
        glassSurface(shape, interactive: false, dark: true)
    }

    /// Places a view at a rectangle in its parent's coordinates.
    func place(_ rect: CGRect) -> some View {
        frame(width: max(0, rect.width), height: max(0, rect.height))
            .position(x: rect.midX, y: rect.midY)
    }
}

/// A 44-point round glass button with an icon.
struct SpotCircleButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 17
    var weight: Font.Weight = .semibold
    var tint: Color? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: weight))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(SinkButtonStyle())
        .spotGlass(Circle(), tint: tint)
        .accessibilityLabel(label)
    }
}

/// The count in a rounded square, Poyolu's tabs icon.
struct SpotTabCount: View {
    let count: Int
    var side: CGFloat = 20

    var body: some View {
        Text(count > 99 ? "∞" : "\(count)")
            .font(.system(size: side * 0.55, weight: .heavy))
            .frame(width: side, height: side)
            // Drawn in the surrounding ink, like every other bar icon.
            .overlay(RoundedRectangle(cornerRadius: side * 0.3, style: .continuous).stroke(lineWidth: side * 0.1))
            .contentTransition(.numericText())
    }
}

/// A screen title with a round glass back button.
struct SpotHeader: View {
    let title: String
    var large = true
    let back: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            SpotCircleButton(symbol: "chevron.backward", label: "Back", action: back)
            Text(title)
                .scaledFont(large ? 32 : 24, weight: .heavy, relativeTo: large ? .largeTitle : .title2)
                .tracking(large ? -0.6 : 0)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }
}

/// A small grey section label above a group.
struct SpotLabel: View {
    let text: String
    var top: CGFloat = PoyoluSpacing.section

    init(_ text: String, top: CGFloat = PoyoluSpacing.section) {
        self.text = text
        self.top = top
    }

    var body: some View {
        Text(text)
            .font(PoyoluTypography.section)
            .foregroundStyle(Spot.label)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PoyoluSpacing.row)
            .padding(.top, top)
            .padding(.bottom, PoyoluSpacing.caption)
    }
}

/// Rows on a rounded translucent card, divided by hairlines.
struct SpotGroup<Content: View>: View {
    @Environment(\.spotGroupGlass) private var glass
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 0.5).padding(.leading, PoyoluSpacing.row)
                    }
                    row
                }
            }
        }
        .background {
            // The page or sheet already owns the blur. One compositing pass
            // for the backdrop, with inexpensive translucent groups over it.
            PoyoluSurfaces.group.fill(glass ? Color.white.opacity(0.09) : Spot.groupFill)
                .overlay(PoyoluSurfaces.group.strokeBorder(.white.opacity(glass ? 0.10 : 0.04), lineWidth: 0.5))
        }
        .clipShape(PoyoluSurfaces.group)
    }
}

/// A row: title (and an optional grey line under it) with something on
/// the right.
struct SpotRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var minHeight: CGFloat = PoyoluSpacing.rowHeight
    @ViewBuilder var trailing: Trailing

    private var copy: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(PoyoluTypography.row)
            if let subtitle {
                Text(subtitle).font(PoyoluTypography.secondary).foregroundStyle(Spot.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        HStack(spacing: 8) {
            copy
            trailing
        }
        .padding(.horizontal, PoyoluSpacing.row)
        .padding(.vertical, subtitle == nil ? 6 : 9)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
        .contentShape(Rectangle())
    }
}

extension SpotRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, minHeight: CGFloat = PoyoluSpacing.rowHeight) {
        self.init(title: title, subtitle: subtitle, minHeight: minHeight) { EmptyView() }
    }
}

/// A row with a switch.
struct SpotToggleRow: View {
    let title: String
    var subtitle: String? = nil
    let isOn: Bool
    let set: (Bool) -> Void

    var body: some View {
        SpotRow(title: title, subtitle: subtitle) {
            Toggle(title, isOn: Binding(get: { isOn }, set: set))
                .labelsHidden()
                .tint(Spot.switchOn)
        }
    }
}

/// A row that opens something: value in grey and a chevron.
struct SpotLinkRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    var subtitle: String? = nil
    var value: String = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            let stacked = !value.isEmpty && (typeSize >= .xxLarge || value.count > 18)
            let detail = stacked ? [subtitle, value].compactMap { $0 }.joined(separator: "\n") : subtitle
            SpotRow(title: title, subtitle: detail) {
                if !value.isEmpty && !stacked {
                    Text(value).font(.subheadline).foregroundStyle(Spot.secondary).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.4))
            }
        }
        .buttonStyle(PoyoluControls())
    }
}

/// Segmented choices on a translucent card, the chosen one lit.
struct SpotSegments<Value: Hashable>: View {
    @Environment(\.poyoluLowPower) private var saving
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.settingsMotionEnabled) private var motion
    @Environment(\.dynamicTypeSize) private var size
    let options: [(Value, String)]
    let selection: Value
    let pick: (Value) -> Void

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        layout {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let on = option.0 == selection
                Button {
                    withAnimation(reduced || saving || !motion ? nil : PoyoluMotion.resize) { pick(option.0) }
                } label: {
                    Text(option.1)
                        .font(PoyoluTypography.result)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: PoyoluSpacing.touch)
                        .background(Capsule().fill(on ? Spot.segmentOn : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Spot.groupFill))
    }
}

/// An icon on a small coloured rounded square, as in lists.
struct SpotIconSquare: View {
    let symbol: String
    let color: Color
    var side: CGFloat = 30
    var radius: CGFloat = 9

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: side * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color))
    }
}

/// The colour that stands for a site: its own page colour if Poyolu has
/// seen it, else a stable colour from its name.
@MainActor
func spotSiteColor(_ url: URL?, live: UIColor? = nil) -> Color {
    if let live, !live.isNearlyWhiteOrBlack { return Color(uiColor: live) }
    return SiteMonogram.color(for: url)
}
