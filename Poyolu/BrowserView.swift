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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var barCollapsed = false
    /// How far the page has been dragged sideways by a swipe on the bar.
    @State private var swipeOffset: CGFloat = 0
    @State private var pageWidth: CGFloat = 390

    private var barOnTop: Bool { horizontalSizeClass == .regular && verticalSizeClass == .regular }
    private var isLandscapePhone: Bool { verticalSizeClass == .compact }
    private var overview: Bool { model.isShowingTabSwitcher }
    private var canCycleTabs: Bool { model.tabs.tabs(in: model.selectedMode).count > 1 }

    var body: some View {
        @Bindable var model = model
        @Bindable var sync = sync
        ZStack {
            Color.black.ignoresSafeArea()
            pageLayer
            if !barOnTop {
                VStack {
                    Spacer()
                    Group {
                        if barCollapsed {
                            CollapsedBar { withAnimation(.poyoluMorph) { barCollapsed = false } }
                                .transition(.condense)
                        } else {
                            FloatingBar()
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, isLandscapePhone ? 2 : 4)
                    .simultaneousGesture(barSwipe)
                }
                .opacity(overview ? 0 : 1)
                .offset(y: overview ? 40 : 0)
            }
            if overview {
                TabSwitcherView(initialMode: model.selectedMode)
                    .transition(.condense)
                    .zIndex(2)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .poyoluRecede, value: overview)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { pageWidth = max(proxy.size.width, 1) }
                    .onChange(of: proxy.size.width) { _, width in pageWidth = max(width, 1) }
            }
        }
        .background {
            if let webTab = model.selectedWebTab {
                ScrollWatcher(webTab: webTab) { down in
                    guard !barOnTop, model.settings.hideToolbarOnScroll || isLandscapePhone else { return }
                    if down != barCollapsed { withAnimation(.poyoluMorph) { barCollapsed = down } }
                }
            }
        }
        .onChange(of: model.tabs.selectedID) { _, _ in barCollapsed = false }
        .sensoryFeedback(.selection, trigger: model.tabs.selectedID)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: overview)
        .statusBarHidden(isLandscapePhone && barCollapsed)
        .tint(model.selectedMode == .private ? Theme.privateTint : Color.accentColor)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glassSurface(Capsule(), interactive: false)
                    .padding(.bottom, 96)
                    .transition(.condense)
                    .allowsHitTesting(false)
            }
        }
        .animation(.poyoluMorph, value: model.toast)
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

    /// The page (or start page), which recedes when the tab overview opens
    /// and turns like a card when the bar is swiped.
    private var pageLayer: some View {
        let progress = swipeOffset / pageWidth
        return VStack(spacing: 0) {
            if barOnTop {
                FloatingBar()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .simultaneousGesture(barSwipe)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: overview || swipeOffset != 0 ? 44 : 0, style: .continuous))
        .scaleEffect(overview ? 0.84 : 1 - abs(progress) * 0.1)
        .offset(x: swipeOffset)
        .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(progress) * -28), axis: (x: 0, y: 1, z: 0),
                          anchor: progress < 0 ? .trailing : .leading, perspective: 0.55)
        .blur(radius: overview ? 18 : 0)
        .opacity(overview ? 0.35 : 1)
        .ignoresSafeArea(.container, edges: barOnTop ? [] : .bottom)
        .allowsHitTesting(!overview)
    }

    @ViewBuilder private var content: some View {
        if let webTab = model.selectedWebTab {
            WebViewHost(webView: webTab.webView, bottomInset: barOnTop ? 0 : (barCollapsed ? 40 : 66))
        } else {
            EssentialsView()
        }
    }

    // MARK: - Bar gestures (as in Safari)

    /// Swipe the bar sideways to move between tabs; swipe it up for all tabs.
    private var barSwipe: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard !model.isEditingAddress else { return }
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height) else { return }
                // Resist when there's no other tab to go to.
                swipeOffset = canCycleTabs ? dx : dx * 0.22
            }
            .onEnded { value in
                guard !model.isEditingAddress else { return }
                let dx = value.predictedEndTranslation.width
                let dy = value.translation.height
                if dy < -44, abs(dy) > abs(value.translation.width) {
                    withAnimation(.poyoluLand) { swipeOffset = 0 }
                    model.showTabOverview()
                } else if canCycleTabs, abs(dx) > pageWidth * 0.3 {
                    turnPage(forward: dx < 0)
                } else {
                    withAnimation(.poyoluLand) { swipeOffset = 0 }
                }
            }
    }

    /// The page turns away, the next tab turns in from the other side.
    private func turnPage(forward: Bool) {
        let away = forward ? -pageWidth : pageWidth
        withAnimation(.easeIn(duration: reduceMotion ? 0.05 : 0.17)) {
            swipeOffset = away
        } completion: {
            model.cycleTabs(by: forward ? 1 : -1)
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { swipeOffset = -away * 0.6 }
            withAnimation(.poyoluLand) { swipeOffset = 0 }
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

/// The slim pill shown while the toolbar is tucked away; tap to bring it back.
private struct CollapsedBar: View {
    @Environment(BrowserModel.self) private var model
    let expand: () -> Void

    var body: some View {
        Button(action: expand) {
            HStack(spacing: 5) {
                if model.selectedMode == .private {
                    Image(systemName: "eyeglasses")
                }
                Text(AddressResolver.displayHost(for: model.selectedTab?.url))
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .glassSurface(Capsule())
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel("Show toolbar")
    }
}

/// The floating glass bar: back (and forward, when there is one), the
/// address pill, the menu and the tabs button. While the address is being
/// edited the side buttons melt away and the pill takes the whole width.
struct FloatingBar: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 8) {
                if !model.isEditingAddress {
                    NavigationCluster(webTab: model.selectedWebTab)
                        .transition(.condense)
                }
                AddressField()
                if !model.isEditingAddress {
                    BrowserMenu()
                        .transition(.condense)
                    TabsButton()
                        .transition(.condense)
                }
            }
            .foregroundStyle(.primary)
        }
        .animation(.poyoluMorph, value: model.isEditingAddress)
    }
}

private struct NavigationCluster: View {
    var webTab: WebTab?

    var body: some View {
        if let webTab {
            Live(webTab: webTab)
        } else {
            glassIconButton("chevron.backward", "Back") {}
                .disabled(true)
                .opacity(0.45)
        }
    }

    private struct Live: View {
        @ObservedObject var webTab: WebTab

        var body: some View {
            HStack(spacing: 8) {
                glassIconButton("chevron.backward", "Back") { webTab.goBack() }
                    .disabled(!webTab.canGoBack)
                    .opacity(webTab.canGoBack ? 1 : 0.45)
                if webTab.canGoForward {
                    glassIconButton("chevron.forward", "Forward") { webTab.goForward() }
                        .transition(.condense)
                }
            }
            .animation(.poyoluMorph, value: webTab.canGoForward)
        }
    }
}

/// A round glass button with an SF Symbol.
@MainActor
func glassIconButton(_ symbol: String, _ label: String, size: CGFloat = 48,
                     action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .glassCircle(size)
    }
    .buttonStyle(SinkButtonStyle())
    .accessibilityLabel(label)
}

/// The ⋯ menu: page tools, site controls, tabs and settings.
private struct BrowserMenu: View {
    var body: some View {
        Menu {
            PageMenuContent()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .glassCircle(48)
        }
        .accessibilityLabel("Menu")
    }
}

/// Opens the tab overview. Press and hold for new and close, as in Safari.
private struct TabsButton: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        let count = model.tabs.tabs(in: model.selectedMode).count
        Button {
            model.showTabOverview()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(lineWidth: 1.7)
                    .frame(width: 22, height: 22)
                Text(count > 99 ? "∞" : "\(count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .contentTransition(.numericText())
            }
            .glassCircle(48)
        }
        .buttonStyle(SinkButtonStyle())
        .animation(.poyoluMorph, value: count)
        .contextMenu {
            Button { model.newTab(mode: .normal) } label: { Label("New Tab", systemImage: "plus.square.on.square") }
            Button { model.newTab(mode: .private) } label: { Label("New Private Tab", systemImage: "eyeglasses") }
            Divider()
            Button(role: .destructive) { model.closeSelectedTab() } label: { Label("Close This Tab", systemImage: "xmark") }
        }
        .accessibilityLabel("Tabs, \(count) open")
    }
}
