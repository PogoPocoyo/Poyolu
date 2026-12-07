import PoyoluCore
import PoyoluSync
import SwiftUI
import UIKit

/// The main screen: page content plus the address bar and controls. On iPhone
/// the bar sits at the bottom (one row in landscape) and tucks away while
/// scrolling down; on iPad (regular width) it moves to the top.
struct BrowserView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(SyncModel.self) private var sync
    @Environment(ZenPasswordsModel.self) private var passwords
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var barCollapsed = false

    private var barOnTop: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }
    private var isLandscapePhone: Bool { verticalSizeClass == .compact }

    var body: some View {
        @Bindable var model = model
        @Bindable var sync = sync
        VStack(spacing: 0) {
            if barOnTop {
                BrowserBar(compact: false)
                Divider()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !barOnTop {
                if barCollapsed {
                    CollapsedBar { withAnimation(.snappy) { barCollapsed = false } }
                } else {
                    Divider()
                    BrowserBar(compact: !isLandscapePhone)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .background {
            if let webTab = model.selectedWebTab {
                ScrollWatcher(webTab: webTab) { down in
                    guard !barOnTop, model.settings.hideToolbarOnScroll || isLandscapePhone else { return }
                    if down != barCollapsed { withAnimation(.snappy) { barCollapsed = down } }
                }
            }
        }
        .onChange(of: model.tabs.selectedID) { _, _ in barCollapsed = false }
        .statusBarHidden(isLandscapePhone && barCollapsed)
        .tint(model.selectedMode == .private ? Color.purple : Color.accentColor)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 110)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.toast)
        .alert("Passkey Sign-in Isn't Available Here",
               isPresented: Binding(get: { model.passkeyFallbackURL != nil },
                                    set: { if !$0 { model.passkeyFallbackURL = nil } }),
               presenting: model.passkeyFallbackURL) { url in
            Button("Open in Safari") {
                model.openInSafari(url)
                model.passkeyFallbackURL = nil
            }
            Button("Not Now", role: .cancel) { model.passkeyFallbackURL = nil }
        } message: { _ in
            Text("This build of Poyolu can't use passkeys, because iOS only allows that for browsers Apple has approved. If you didn't cancel the request yourself, open this page in Safari to sign in with your passkey.")
        }
        .overlay {
            if model.isPrivateLocked && model.selectedMode == .private {
                PrivateLockView()
            }
        }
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
                .environment(sync)
                .environment(passwords)
        }
        .sheet(isPresented: $model.isShowingSyncedTabs) {
            SyncedTabsView { url in model.openSyncedURL(url) }
                .environment(sync)
        }
        .sheet(item: $sync.signInAttempt) { attempt in
            SignInView(attempt: attempt)
                .environment(sync)
        }
        .sheet(isPresented: $model.isShowingHistory) {
            HistoryView()
                .environment(model)
        }
        .sheet(isPresented: $model.isShowingDownloads) {
            DownloadsView()
                .environment(model)
        }
        .sheet(item: $model.readerArticle) { article in
            ReaderView(article: article, isPrivate: model.selectedMode == .private)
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
        .confirmationDialog(
            "Download in Private Tab?",
            isPresented: Binding(get: { model.pendingPrivateDownload != nil },
                                 set: { if !$0, let pending = model.pendingPrivateDownload {
                                     pending.decide(false)
                                     model.pendingPrivateDownload = nil
                                 } }),
            titleVisibility: .visible,
            presenting: model.pendingPrivateDownload
        ) { pending in
            Button("Download and Choose Where to Save") {
                pending.decide(true)
                model.pendingPrivateDownload = nil
            }
            Button("Cancel", role: .cancel) {
                pending.decide(false)
                model.pendingPrivateDownload = nil
            }
        } message: { pending in
            Text("\(pending.filename) will only be saved where you choose in Files. Poyolu won't list it in Downloads.")
        }
        .fileMover(isPresented: Binding(get: { model.downloads.pendingPrivateExport != nil },
                                        set: { if !$0 { model.downloads.finishPrivateExport() } }),
                   file: model.downloads.pendingPrivateExport?.fileURL) { _ in
            model.downloads.finishPrivateExport()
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

/// Reports the selected page's scroll direction.
private struct ScrollWatcher: View {
    @ObservedObject var webTab: WebTab
    let onChange: (Bool) -> Void

    var body: some View {
        Color.clear
            .onChange(of: webTab.isScrollingDown) { _, down in onChange(down) }
    }
}

/// The slim bar shown while the toolbar is tucked away; tap to bring it back.
private struct CollapsedBar: View {
    @Environment(BrowserModel.self) private var model
    let expand: () -> Void

    var body: some View {
        Button(action: expand) {
            HStack(spacing: 4) {
                if model.selectedMode == .private {
                    Image(systemName: "eyeglasses")
                }
                Text(AddressResolver.displayHost(for: model.selectedTab?.url))
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(.bar)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show toolbar")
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
    .hoverEffect(.highlight)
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

/// The ⋯ menu: page tools, site controls, tabs and settings.
private struct BrowserMenu: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        Menu {
            PageMenuContent()
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 40)
        }
        .hoverEffect(.highlight)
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
        .hoverEffect(.highlight)
        .accessibilityLabel("Tabs, \(count) open")
    }
}
