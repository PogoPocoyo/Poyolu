import PoyoluCore
import SwiftUI

/// The address/search field. At rest it shows the site name; tapping it
/// shows the full address for editing.
struct AddressField: View {
    @Environment(BrowserModel.self) private var model
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var isPrivate: Bool { model.selectedMode == .private }

    var body: some View {
        HStack(spacing: 10) {
            field
            if isFocused {
                Button("Cancel") { isFocused = false }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.poyoluMorph, value: isFocused)
    }

    private var field: some View {
        HStack(spacing: 6) {
            if isPrivate {
                Image(systemName: "eyeglasses")
                    .foregroundStyle(Theme.privateTint)
                    .accessibilityLabel("Private")
            }
            ZStack(alignment: .leading) {
                TextField("Search or enter address", text: $text)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($isFocused)
                    .onSubmit(submit)
                    .opacity(isFocused ? 1 : 0)
                    .accessibilityLabel("Address")
                if !isFocused {
                    Button {
                        isFocused = true
                    } label: {
                        Text(restingText)
                            .lineLimit(1)
                            .foregroundStyle(restingIsPlaceholder ? .secondary : .primary)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(restingIsPlaceholder ? "Search or enter address" : "Address, \(restingText)")
                }
            }
            if isFocused {
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Clear")
                }
            } else if let webTab = model.selectedWebTab {
                ReloadButton(webTab: webTab)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .glassSurface(Capsule(), tint: isPrivate ? Theme.privateTint.opacity(0.4) : nil)
        .overlay {
            if let webTab = model.selectedWebTab {
                LoadingHalo(webTab: webTab)
            }
        }
        .onChange(of: isFocused) { _, focused in
            text = focused ? (model.selectedTab?.url?.absoluteString ?? "") : ""
            model.isEditingAddress = focused
        }
        .onChange(of: model.addressFocusRequest) { _, _ in
            isFocused = true
        }
    }

    private var restingIsPlaceholder: Bool { model.selectedTab?.url == nil }

    private var restingText: String {
        guard let url = model.selectedTab?.url else { return "Search or enter address" }
        let host = AddressResolver.displayHost(for: url)
        return host.isEmpty ? url.absoluteString : host
    }

    private func submit() {
        model.submitAddress(text)
        isFocused = false
    }
}

private struct ReloadButton: View {
    @ObservedObject var webTab: WebTab

    var body: some View {
        Button {
            webTab.reloadOrStop()
        } label: {
            Image(systemName: webTab.isLoading ? "xmark" : "arrow.clockwise")
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 32, height: 32)
        }
        .accessibilityLabel(webTab.isLoading ? "Stop" : "Reload")
    }
}

/// While a page loads, a point of light runs around the address pill's rim,
/// its trail growing as the page arrives.
private struct LoadingHalo: View {
    @ObservedObject var webTab: WebTab

    var body: some View {
        let head = max(0.04, webTab.progress)
        Capsule()
            .trim(from: max(0, head - 0.22), to: head)
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .shadow(color: Color.accentColor.opacity(0.9), radius: 6)
            .opacity(webTab.isLoading ? 1 : 0)
            .animation(.easeOut(duration: 0.3), value: webTab.progress)
            .animation(.easeOut(duration: 0.45), value: webTab.isLoading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
