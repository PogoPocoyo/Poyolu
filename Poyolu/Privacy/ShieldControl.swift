import PoyoluCore
import SwiftUI

/// Derived from the same effective site preference as the controls in the sheet.
enum ShieldStatus: Equatable {
    case protected, custom, updating, off
    @MainActor init(_ model: BrowserModel) {
        let site = model.selectedProtection
        if !model.settings.contentBlocking || site.blockingEnabled == false { self = .off }
        else if model.blocker.isUpdating || model.blocker.isCompiling { self = .updating }
        else if site.hasShieldOverrides || model.settings.protectionMode == .custom { self = .custom }
        else { self = .protected }
    }
    var symbol: String {
        switch self {
        case .off: "shield.slash"
        case .custom: "shield.lefthalf.filled"
        case .updating: "shield"
        case .protected: "checkmark.shield.fill"
        }
    }
    var label: String {
        switch self {
        case .off: "Off"
        case .custom: "Custom"
        case .updating: "Updating filters"
        case .protected: "Protection on"
        }
    }
}

struct ShieldGlyph: View {
    let state: ShieldStatus
    let ink: Color
    var large = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving

    var body: some View {
        ZStack {
            Image(systemName: state.symbol)
                .font(.system(size: large ? 28 : 18, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(large && state == .protected ? Theme.shieldGreen : ink)
                .opacity(state == .off ? 0.7 : 1)
                .contentTransition(reduced || saving ? .opacity : .symbolEffect(.replace))
            if state == .updating && !reduced && !saving {
                ProgressView().controlSize(.mini).tint(ink).scaleEffect(large ? 0.85 : 0.55)
            }
        }
        .frame(width: PoyoluSpacing.touch, height: PoyoluSpacing.touch)
        .animation(reduced || saving ? nil : PoyoluMotion.rearrange, value: state)
        .accessibilityHidden(true)
    }
}

struct ShieldControl: View {
    @Environment(BrowserModel.self) private var model
    let ink: Color
    let action: () -> Void

    var body: some View {
        let state = ShieldStatus(model)
        Button(action: action) {
            ShieldGlyph(state: state, ink: ink).contentShape(Rectangle())
        }
        .buttonStyle(PoyoluControls(compression: 0.90))
        .accessibilityLabel("Site protection")
        .accessibilityValue(state.label)
        .accessibilityIdentifier("address.shields")
    }
}

/// The sheet is the single floating surface. The OS supplies its native
/// material unless a solid background or the older frosted look is needed.
struct ShieldPresentation: ViewModifier {
    @AppStorage(SettingsAppearance.flatKey) private var flat = false
    @AppStorage(PoyoluMaterial.storageKey) private var material = PoyoluMaterial.liquidGlass.rawValue
    @Environment(\.accessibilityReduceTransparency) private var solid

    func body(content: Content) -> some View {
        if solid || flat {
            content.presentationBackground(Color(white: 0.16))
        } else if #available(iOS 26.0, *), material == PoyoluMaterial.liquidGlass.rawValue {
            content
        } else {
            content.presentationBackground(.regularMaterial)
        }
    }
}
