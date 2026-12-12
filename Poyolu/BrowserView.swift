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
    /// Once the tab overview has fully covered the page, the page stops
    /// being drawn (it would only be blurred and hidden underneath).
    @State private var pageCoveredByOverview = false

    private var barOnTop: Bool {
        (horizontalSizeClass == .regular && verticalSizeClass == .regular) || model.toolbar.barPosition == .top
    }
    private var isLandscapePhone: Bool { verticalSizeClass == .compact }
    private var overview: Bool { model.isShowingTabSwitcher }
    private var canCycleTabs: Bool { model.sectionTabs.count > 1 }
    /// The start page has no bottom bar: its search bar glides down into it.
    private var onStartPage: Bool { model.selectedWebTab == nil }
    private var hidesIsland: Bool {
        overview || model.isShowingSearch || model.isShowingPageMenu || onStartPage || fullPage
    }
    /// Settings and the Library cover the whole screen, pushed in from the side.
    private var fullPage: Bool { model.isShowingSettings || model.isShowingLibrary }

    var body: some View {
        @Bindable var model = model
        @Bindable var sync = sync
        ZStack {
            Color.black.ignoresSafeArea()
            pageLayer
            if !barOnTop {
                VStack {
                    Spacer()
                    Island(collapsed: barCollapsed, oneRowOnly: isLandscapePhone) { withAnimation(.poyoluMorph) { barCollapsed = false } }
                        .frame(maxWidth: isLandscapePhone ? 640 : 560)
                        .padding(.horizontal, 10)
                        .padding(.bottom, isLandscapePhone ? 2 : 4)
                        .simultaneousGesture(barSwipe)
                }
                .opacity(hidesIsland ? 0 : 1)
                .allowsHitTesting(!hidesIsland)
                .scaleEffect(model.isShowingPageMenu ? 1.08 : 1, anchor: .bottom)
                .offset(y: overview ? 40 : 0)
                .blur(radius: model.isShowingSearch ? 10 : 0)
            }
            if model.isShowingSearch {
                SearchOverlay()
                    .transition(.asymmetric(insertion: .condense.combined(with: .scale(scale: 0.94, anchor: .bottom)),
                                            removal: .opacity))
                    .zIndex(3)
            }
            if model.isShowingPageMenu {
                // The dim only fades; the card alone rises.
                Color.black.opacity(0.22)
                    .ignoresSafeArea()
                    .onTapGesture { model.isShowingPageMenu = false }
                    .transition(.opacity)
                    .zIndex(3.5)
                    .accessibilityHidden(true)
            }
            if model.isShowingPageMenu {
                PageMenuOverlay()
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.5, anchor: .bottom).combined(with: .condense),
                        removal: .move(edge: .bottom).combined(with: .opacity)))
                    .zIndex(4)
            }
            if overview {
                TabSwitcherView(initial: model.overviewSection
                                ?? (model.selectedMode == .private ? .privateTabs : .space(model.spaces.currentID)))
                    // It arrives like a new screen, pushed in from the side.
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(2)
            }
            if model.isShowingLibrary {
                LibraryView()
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(5)
            }
            if model.isShowingSettings {
                SettingsView()
                    .environment(sync)
                    .environment(passwords)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    .zIndex(6)
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .poyoluRecede, value: model.isShowingSettings)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .poyoluRecede, value: model.isShowingLibrary)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .poyoluRecede, value: overview)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .poyoluMorph, value: model.isShowingSearch)
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .poyoluLand, value: model.isShowingPageMenu)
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
                    let shrinks = model.selectedSiteBar.shrink ?? model.settings.hideToolbarOnScroll
                    guard !barOnTop, shrinks || isLandscapePhone else { return }
                    if down != barCollapsed { withAnimation(.poyoluMorph) { barCollapsed = down } }
                }
            }
        }
        .onChange(of: model.tabs.selectedID) { _, _ in barCollapsed = false }
        .onChange(of: overview) { _, shown in
            guard shown else {
                pageCoveredByOverview = false
                return
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                if model.isShowingTabSwitcher { pageCoveredByOverview = true }
            }
        }
        .sensoryFeedback(.selection, trigger: model.tabs.selectedID)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: overview)
        // A tap of feedback when a tab opens or closes, and when a page is
        // pinned (success) or unpinned.
        .sensoryFeedback(.impact(weight: .light), trigger: model.tabs.tabs.count)
        .sensoryFeedback(trigger: model.essentials.pins.count) { old, new in
            new > old ? .success : .impact(weight: .light)
        }
        .statusBarHidden(isLandscapePhone && barCollapsed)
        .tint(model.selectedMode == .private ? Theme.privateTint : Color.accentColor)
        .overlay(alignment: .top) {
            if let toast = model.toast {
                Text(toast)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glassSurface(Capsule(), interactive: false)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .condense))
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
        .sheet(isPresented: $model.isShowingToolbarCustomizer) {
            CustomizeToolbarView()
                .environment(model)
        }
        .sheet(isPresented: $model.isShowingSyncedTabs) {
            SyncedTabsView { url in model.openSyncedURL(url) }
                .environment(sync)
        }
        .sheet(item: $sync.signInAttempt) { attempt in
            SignInView(attempt: attempt)
                .environment(sync)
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
            if barOnTop && !onStartPage {
                Island()
                    .frame(maxWidth: 720)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .simultaneousGesture(barSwipe)
                    .opacity(model.isShowingSearch || model.isShowingPageMenu ? 0 : 1)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { SiteColorBackdrop(tinted: model.toolbar.glass == .tinted) }
        .clipShape(RoundedRectangle(cornerRadius: swipeOffset != 0 ? 44 : 0, style: .continuous))
        .scaleEffect(1 - abs(progress) * 0.1)
        // While the tab overview is pushed in over it, the page slides a
        // little the other way and dims, as screens do in a navigation stack.
        .offset(x: swipeOffset + (overview && !reduceMotion ? -pageWidth * 0.28 : 0))
        .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(progress) * -28), axis: (x: 0, y: 1, z: 0),
                          anchor: progress < 0 ? .trailing : .leading, perspective: 0.55)
        .ignoresSafeArea(.container, edges: fullBleedEdges)
        .overlay {
            Color.black.opacity(overview ? 0.45 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .opacity(pageCoveredByOverview ? 0 : 1)
        .allowsHitTesting(!overview)
    }

    @ViewBuilder private var content: some View {
        if let webTab = model.selectedWebTab {
            WebViewHost(webView: webTab.webView, bottomInset: bottomInset)
        } else {
            StartPageView()
        }
    }

    private var fullBleedEdges: Edge.Set {
        // The start page draws its own background under the status bar and
        // keeps its content below it.
        if barOnTop { return [] }
        return .bottom
    }

    /// Room under the page for the island, so the end of a page scrolls clear.
    private var bottomInset: CGFloat {
        if barOnTop { return 0 }
        if barCollapsed { return 44 }
        switch model.toolbar.layout {
        case .floating: return isLandscapePhone ? 66 : 74
        case .twoRow: return isLandscapePhone ? 66 : 110
        case .oneRow: return 66
        }
    }

    // MARK: - Bar gestures (as in Safari)

    /// Swipe the bar sideways to move between tabs; swipe it up for all tabs.
    private var barSwipe: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard !model.isEditingAddress else { return }
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height),
                      model.toolbar.sideSwipeAction == .switchTabs else { return }
                // Resist when there's no other tab to go to.
                swipeOffset = canCycleTabs ? dx : dx * 0.22
            }
            .onEnded { value in
                guard !model.isEditingAddress else { return }
                let dx = value.predictedEndTranslation.width
                let dy = value.translation.height
                if dy < -44, abs(dy) > abs(value.translation.width) {
                    withAnimation(.poyoluLand) { swipeOffset = 0 }
                    switch model.toolbar.upSwipeAction {
                    case .tabOverview: model.showTabOverview()
                    case .pageMenu: model.isShowingPageMenu = true
                    case .newTab: model.newTab(mode: model.selectedMode, focus: false)
                    case .off: break
                    }
                } else if model.toolbar.sideSwipeAction == .backForward, abs(value.translation.width) > 70,
                          abs(value.translation.width) > abs(dy) {
                    if value.translation.width > 0 { model.goBack() } else { model.goForward() }
                } else if model.toolbar.sideSwipeAction == .switchTabs, canCycleTabs, abs(dx) > pageWidth * 0.3 {
                    turnPage(forward: dx < 0)
                } else {
                    withAnimation(.poyoluLand) { swipeOffset = 0 }
                }
            }
    }

    /// The page turns away, the next tab turns in from the other side.
    private func turnPage(forward: Bool) {
        let away = forward ? -pageWidth : pageWidth
        withAnimation(reduceMotion ? .easeIn(duration: 0.05) : .poyoluFling) {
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
    let webTab: WebTab
    let onChange: (Bool) -> Void

    var body: some View {
        Color.clear
            .onChange(of: webTab.isScrollingDown) { _, down in onChange(down) }
    }
}

/// A round glass button with an SF Symbol.
@MainActor
func glassIconButton(_ symbol: String, _ label: String, size: CGFloat = 48,
                     action: @escaping () -> Void) -> some View {
    let slack = max(0, (44 - size) / 2)
    return Button(action: action) {
        Image(systemName: symbol)
            .scaledFont(17, weight: .medium, relativeTo: .body)
            .glassCircle(size)
            // At least 44 points to tap, as Apple recommends, without
            // changing the button's drawn size or the layout.
            .padding(slack)
            .contentShape(Rectangle())
            .padding(-slack)
    }
    .buttonStyle(SinkButtonStyle())
    .accessibilityLabel(label)
}

/// Fills behind the page with the site's own colour, so the status bar
/// area takes on the site's colour, as in Safari.
private struct SiteColorBackdrop: View {
    @Environment(BrowserModel.self) private var model
    let tinted: Bool

    var body: some View {
        if tinted {
            PageObserver(webTab: model.selectedWebTab, record: model.selectedTab) { page in
                Color(uiColor: page.siteColor ?? .systemBackground)
                    .animation(.poyoluFade, value: page.siteColor)
            }
        } else {
            Color(.systemBackground)
        }
    }
}
