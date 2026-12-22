import SwiftUI

/// Spacing belongs to the containing surface. Child panes don't add another gutter.
enum PoyoluSpacing {
    static let screen: CGFloat = 16
    static let row: CGFloat = 14
    static let section: CGFloat = 16
    static let caption: CGFloat = 6
    static let touch: CGFloat = 44
    static let rowHeight: CGFloat = 48
    static let preview: CGFloat = 80
    static let bottom: CGFloat = 16
    static let groupRadius: CGFloat = 22
    static let panelRadius: CGFloat = 28
    static let controlRadius: CGFloat = 18
}

enum PoyoluTypography {
    static let title = Font.title2.bold()
    static let row = Font.callout
    static let secondary = Font.footnote
    static let section = Font.footnote.weight(.medium)
    static let result = Font.subheadline.weight(.semibold)
    static let icon = Font.system(size: 17, weight: .semibold)
}

enum PoyoluMotion {
    static let press = Animation.easeOut(duration: 0.10)
    static let insert = Animation.easeOut(duration: 0.18)
    static let remove = Animation.easeIn(duration: 0.14)
    static let rearrange = Animation.easeInOut(duration: 0.22)
    static let resize = Animation.spring(duration: 0.28, bounce: 0.04)
    static let present = Animation.spring(duration: 0.25, bounce: 0.02)
    static let dismiss = Animation.easeInOut(duration: 0.19)
    static let page = Animation.timingCurve(0.2, 0.9, 0.25, 1, duration: 0.33)
    static let pill = Animation.spring(response: 0.32, dampingFraction: 0.94)
    static let card = Animation.spring(duration: 0.33, bounce: 0.015)
    static let lift = Animation.spring(duration: 0.17, bounce: 0.025)
    static let fade = Animation.easeOut(duration: 0.14)

    static func result(fromTop: Bool, simplified: Bool) -> AnyTransition {
        if simplified { return .opacity.animation(fade) }
        return .asymmetric(
            insertion: .offset(y: fromTop ? -7 : 7).combined(with: .opacity).animation(insert),
            removal: .opacity.combined(with: .scale(scale: 0.98)).animation(remove))
    }

    static func cascade(_ index: Int) -> Animation {
        page.delay(0.04 * Double(min(max(index + 1, 0), 6)))
    }
}

enum PoyoluSurfaces {
    static var group: RoundedRectangle {
        RoundedRectangle(cornerRadius: PoyoluSpacing.groupRadius, style: .continuous)
    }
    static var panel: RoundedRectangle {
        RoundedRectangle(cornerRadius: PoyoluSpacing.panelRadius, style: .continuous)
    }
}

/// Feedback inside an existing glass surface. Never add another blur per row.
struct PoyoluControls: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
    @Environment(\.settingsMotionEnabled) private var motion
    var compression: CGFloat = 0.982
    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        let animated = motion && !reduced && !saving
        configuration.label
            .scaleEffect(down && animated ? compression : 1)
            .opacity(down ? 0.72 : 1)
            .animation(animated ? PoyoluMotion.press : nil, value: down)
    }
}

extension View {
    /// Common insets for pages that retain native form semantics.
    func poyoluForm() -> some View {
        scrollContentBackground(.hidden)
            .contentMargins(.horizontal, PoyoluSpacing.screen, for: .scrollContent)
            .contentMargins(.top, 4, for: .scrollContent)
            .contentMargins(.bottom, PoyoluSpacing.bottom, for: .scrollContent)
            .listSectionSpacing(PoyoluSpacing.section)
            .environment(\.defaultMinListRowHeight, PoyoluSpacing.rowHeight)
    }
}
