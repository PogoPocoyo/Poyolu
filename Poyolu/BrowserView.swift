import PoyoluCore
import SwiftUI
import UIKit

/// The main screen: page content plus the address bar and controls. On iPhone
/// the bar sits at the bottom; on iPad (regular width) it moves to the top.
struct BrowserView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var barOnTop: Bool { horizontalSizeClass == .regular }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if barOnTop {
                BrowserBar(compact: false)
                Divider()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !barOnTop {
                Divider()
                BrowserBar(compact: true)
            }
        }
        .tint(model.selectedMode == .private ? Color.purple : Color.accentColor)
        .sheet(item: $model.peek, onDismiss: { model.peekDidDismiss() }) { peek in
            PeekView(webTab: peek)
                .environment(model)
        }
        .sheet(isPresented: $model.isShowingTabSwitcher) {
            TabSwitcherView(initialMode: model.selectedMode)
                .environment(model)
        }
        .sheet(isPresented: $model.isShowingSettings) {
            SettingsView()
                .environment(model)
        }
        .confirmationDialog(
            "Open in Another App?",
            isPresented: Binding(get: { model.pendingExternalURL != nil },
                                 set: { if !$0 { model.pendingExternalURL = nil } }),
            titleVisibility: .visible,
            presenting: model.pendingExternalURL
        ) { url in
            Button("Open") {
                UIApplication.shared.open(url)
                model.pendingExternalURL = nil
            }
            Button("Cancel", role: .cancel) { model.pendingExternalURL = nil }
        } message: { url in
            Text("This page wants to open a \(url.scheme ?? "") link outside Poyolu.")
        }
    }

    @ViewBuilder private var content: some View {
        if let webTab = model.selectedWebTab {
            WebViewHost(webView: webTab.webView)
                .ignoresSafeArea(.container, edges: barOnTop ? .bottom : [])
        } else {
            EssentialsView()
        }
    }
}

/// Address/search field and browser controls.
struct BrowserBar: View {
    @Environment(BrowserModel.self) private var model
    let compact: Bool

    var body: some View {
        VStack(spacing: 8) {
            if compact {
                AddressField()
                HStack {
                    navigationButtons
                    Spacer()
                    BrowserMenu()
                    Spacer()
                    TabsButton()
                }
                .padding(.horizontal, 8)
            } else {
                HStack(spacing: 16) {
                    navigationButtons
                    AddressField()
                    BrowserMenu()
                    TabsButton()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, compact ? 4 : 8)
        .background(.bar)
        .overlay(alignment: compact ? .top : .bottom) { ProgressLine() }
    }

    @ViewBuilder private var navigationButtons: some View {
        PageNavigationButtons(webTab: model.selectedWebTab, compact: compact)
    }
}

private struct PageNavigationButtons: View {
    @Environment(BrowserModel.self) private var model
    /// Observed so the buttons enable and disable as the page navigates.
    var webTab: WebTab?
    let compact: Bool

    var body: some View {
        if let webTab {
            Buttons(webTab: webTab, compact: compact)
        } else {
            HStack(spacing: compact ? 0 : 16) {
                barButton("chevron.backward", "Back") {}.disabled(true)
                if compact { Spacer().frame(width: 28) }
                barButton("chevron.forward", "Forward") {}.disabled(true)
            }
        }
    }

    private struct Buttons: View {
        @ObservedObject var webTab: WebTab
        let compact: Bool

        var body: some View {
            HStack(spacing: compact ? 0 : 16) {
                barButton("chevron.backward", "Back") { webTab.goBack() }
                    .disabled(!webTab.canGoBack)
                if compact { Spacer().frame(width: 28) }
                barButton("chevron.forward", "Forward") { webTab.goForward() }
                    .disabled(!webTab.canGoForward)
            }
        }
    }
}

@MainActor
private func barButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .medium))
            .frame(width: 44, height: 40)
    }
    .accessibilityLabel(label)
}

private struct ProgressLine: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        if let webTab = model.selectedWebTab {
            Line(webTab: webTab)
        }
    }

    private struct Line: View {
        @ObservedObject var webTab: WebTab
        var body: some View {
            GeometryReader { proxy in
                Rectangle()
                    .fill(.tint)
                    .frame(width: proxy.size.width * webTab.progress, height: 2)
                    .opacity(webTab.isLoading ? 1 : 0)
                    .animation(.easeOut(duration: 0.2), value: webTab.progress)
            }
            .frame(height: 2)
        }
    }
}

/// The ⋯ menu: pinning, new tabs and settings.
private struct BrowserMenu: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        Menu {
            if model.canPinSelectedPage {
                Button {
                    model.togglePinForSelectedPage()
                } label: {
                    if model.isSelectedPagePinned {
                        Label("Remove from Essentials", systemImage: "pin.slash")
                    } else {
                        Label("Pin to Essentials", systemImage: "pin")
                    }
                }
            }
            Section {
                Button { model.newTab(mode: .normal) } label: {
                    Label("New Tab", systemImage: "plus.square.on.square")
                }
                Button { model.newTab(mode: .private) } label: {
                    Label("New Private Tab", systemImage: "eyeglasses")
                }
            }
            Button { model.isShowingSettings = true } label: {
                Label("Settings", systemImage: "gearshape")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 40)
        }
        .accessibilityLabel("Menu")
    }
}

private struct TabsButton: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        let count = model.tabs.tabs(in: model.selectedMode).count
        Button {
            model.isShowingTabSwitcher = true
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(lineWidth: 1.8)
                    .frame(width: 24, height: 24)
                Text(count > 99 ? "∞" : "\(count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .frame(width: 44, height: 40)
        }
        .accessibilityLabel("Tabs, \(count) open")
    }
}
