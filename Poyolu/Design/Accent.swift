import PoyoluCore
import SwiftUI
import UIKit

extension BrowserAccent {
    var swatch: Color {
        guard rgb != Self.system else { return .blue }
        let c = channels
        return Color(.sRGB, red: c[0], green: c[1], blue: c[2])
    }

    var tintColor: Color {
        guard rgb != Self.system else { return Color(uiColor: .systemBlue) }
        return Color(uiColor: UIColor { traits in
            let c = readable(dark: traits.userInterfaceStyle != .light,
                             highContrast: traits.accessibilityContrast == .high)
            return UIColor(red: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]), alpha: 1)
        })
    }
}

struct AccentOptions: View {
    @AppStorage(BrowserAccent.key) private var stored = BrowserAccent.system
    private static let choices = [
        ("Blue", 0x237aff), ("Sky", 0x5ac8fa), ("Mint", 0x2dc8a6),
        ("Violet", 0x946bff), ("Rose", 0xff497b), ("Orange", 0xff922f)
    ]

    private var custom: Binding<Color> {
        Binding(get: { BrowserAccent(stored).swatch }, set: { color in
            let value = color.resolve(in: EnvironmentValues())
            stored = BrowserAccent(red: Double(value.red), green: Double(value.green),
                                   blue: Double(value.blue)).rgb
        })
    }

    var body: some View {
        SpotLabel("Accent Color")
        SpotGroup {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                ForEach(Self.choices, id: \.1) { name, value in
                    let selected = BrowserAccent(stored).rgb == value
                    Button { stored = value } label: {
                        Circle().fill(BrowserAccent(value).swatch)
                            .frame(width: 30, height: 30)
                            .overlay {
                                if selected {
                                    Image(systemName: "checkmark").font(.caption.bold())
                                        .foregroundStyle(.white).padding(4).background(.black.opacity(0.72), in: Circle())
                                }
                            }
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.horizontal, 10).padding(.vertical, 6)
            ColorPicker("Custom Color", selection: custom, supportsOpacity: false)
                .padding(.horizontal, PoyoluSpacing.row).frame(minHeight: 52)
            Button { stored = BrowserAccent.system } label: {
                SpotRow(title: "System", subtitle: "Use the default iOS accent") {
                    if BrowserAccent(stored).rgb == BrowserAccent.system {
                        Image(systemName: "checkmark").foregroundStyle(.tint)
                    }
                }
            }.buttonStyle(.plain)
        }
    }
}

/// Constant bounds. The contrast keyline separates the accent from any thumbnail.
struct TabFocusRing: View {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
    let visible: Bool
    let radius: CGFloat
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let width: CGFloat = contrast == .increased ? 3.5 : 2.5
        shape.strokeBorder(.black.opacity(0.82), lineWidth: width + 2)
            .overlay(shape.inset(by: 1).strokeBorder(Color.accentColor, lineWidth: width))
            .opacity(visible ? 1 : 0)
            .transaction(value: visible) { transaction in
                transaction.disablesAnimations = false
                transaction.animation = reduced || saving ? PoyoluMotion.press : PoyoluMotion.fade
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
