import PoyoluCore
import SwiftUI
import UIKit
import WebKit

/// What the main screen is showing.
enum SpotMode: Equatable {
    case home, page, search, tabs
}

/// How the page arrives or leaves when the selected tab changes.
enum PageTransition: Equatable {
    /// Grows out of (or shrinks into) a rectangle: a tab card, the bar.
    case zoom(CGRect)
    /// Slides in from the side, as when swiping the bar.
    case slide(Int)
    case fade
}

/// The Spotlight main screen, laid out from the approved mockup: one
/// background behind everything (Haze or Spotlight, edge to edge, under the
/// status bar and the keyboard), the start page, the tab grid, the page, and
/// a single glass search bar that glides between the start page, the top of
/// the keyboard and the navigation bar.
struct SpotBrowser: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(StartLook.welcomeKey) private var showsWelcome = true
    @AppStorage(StartLook.tabsStripKey) private var showsStrip = false
    @AppStorage(StartLook.backgroundKey) private var background = StartBackground.haze.rawValue

    @State private var size = CGSize(width: 430, height: 932)
    @State private var insets = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
    @State private var keyboard: CGFloat = 0
    /// The keyboard's last height, so the bar can rise with it the moment
    /// search starts instead of waiting for it.
    @State private var lastKeyboard: CGFloat = 336
    @State private var awaitingKeyboard = false
    /// A tab opened with + in the tab grid, straight into typing: if search
    /// is cancelled before anything is entered it is thrown away and the
    /// grid comes back, as in Safari. Holds the new tab and the tab before it.
    @State private var draftTab: (id: UUID, previous: UUID?, section: TabSection)?
    /// Which way the last swipe between Spaces on the start page went.
    @State private var spaceSwipe: Edge = .trailing
    @State private var showProtection = false
    @Namespace private var shieldTransition
    @Environment(\.poyoluLowPower) private var saving
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var simpleMotion: Bool { reduceMotion || saving }
    @State private var compact = false
    @State private var revealed = false
    @State private var query = ""
    @State private var historyTerm = ""
    @State private var historyResults: [HistoryEntry] = []
    @State private var selection: TextSelection?
    @State private var searchFrom: SpotMode = .home
    @State private var pillDX: CGFloat = 0
    /// How far a swipe on the bar has pushed the page sideways, Safari
    /// style: the page follows the finger and the next tab slides in.
    @State private var swipeDX: CGFloat = 0
    /// True while a finger drags the address pill. Resets by itself however
    /// the drag ends, even when it's cancelled without an end event.
    @GestureState private var pillDragging = false
    @State private var histPop = false
    @State private var transition: PageTransition = .fade
    @State private var stripIn = true
    /// True once the page has landed in its card in the tab grid; until
    /// then the page itself is the card.
    @State private var pageLanded = false
    @State private var flight = UUID()
    @State private var waitingForThumbnail: UUID?
    @State private var opening: CardCover?
    @State private var landingPose: OverviewPinch.Pose?
    private var trackingPose: OverviewPinch.Pose? {
        guard pinching, !reduceMotion, let tab = model.selectedWebTab else { return nil }
        let center = CGPoint(x: W / 2, y: H / 2)
        return tab.pinchPose ?? OverviewPinch.Pose(scale: tab.pinchScale, anchor: center, midpoint: center)
    }
    @State private var landingProgress: CGFloat = 0
    @Environment(\.scenePhase) private var browserPhase
    private var pinching: Bool { mode == .page && model.selectedWebTab?.isPinching == true }
    private var pinchProgress: CGFloat {
        guard pinching else { return 0 }
        return OverviewPinch.progress(scale: model.selectedWebTab?.pinchScale ?? 1)
    }
    @GestureState private var homeDrag: CGFloat = 0
    /// True once an opaque screen (the page, Settings, the Library) has
    /// finished covering the background: its GPU drift and grain pause.
    @State private var backdropCovered = false
    @State private var coverTask: Task<Void, Never>?
    /// The tab grid's card frames. Not observed: cards report their frames
    /// on every frame of a scroll, which used to redraw this whole screen.
    @State private var cardFrames = CardFrames()
    /// Bumped when the card the page is flying to moves, so it retargets.
    @State private var flyingCardMoves = 0
    /// Whether the tab grid's group on show has website tabs.
    @State private var overviewHasTabs = true
    /// The tab group on show in the grid (nil for Private).
    @State private var overviewGroup: UUID?
    @FocusState private var fieldFocused: Bool

    // MARK: State

    private var hasPage: Bool { model.selectedWebTab != nil }
    private var isPrivate: Bool { model.selectedMode == .private }
    private var mode: SpotMode {
        if model.isShowingSearch { return .search }
        if model.isShowingTabSwitcher { return .tabs }
        return hasPage ? .page : .home
    }
    private var config: ToolbarConfig { model.toolbar }
    private var onTop: Bool { config.barPosition == .top }
    private var stripTabs: [TabRecord] { model.sectionTabs.filter { $0.url != nil } }
    private var hasStrip: Bool { showsStrip && !stripTabs.isEmpty }
    private var siteBar: SiteBar { model.selectedSiteBar }
    private var shrinks: Bool { siteBar.shrink ?? model.settings.hideToolbarOnScroll }
    private var isCompact: Bool { mode == .page && compact }
    private var pickingDistractions: Bool { mode == .page && model.selectedWebTab?.isHidingItems == true }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                StartBackdrop(active: !backdropCovered, group: mode == .tabs ? overviewGroup : nil,
                              // The grid's Private tabs: monochrome, never a group's colour.
                              forcePrivate: mode == .tabs && overviewGroup == nil)
                Color.black
                    .opacity(backgroundDim)
                    .allowsHitTesting(false)
                ZStack(alignment: .topLeading) {
                pageBackdrop
                homeLayer
                SpotOverview(size: size, insets: insets, cardFrames: cardFrames,
                             hiddenCard: pageLanded ? nil : model.tabs.selectedID,
                             hiddenCardMoved: { flyingCardMoves += 1 },
                             showsTabsChanged: { has in if overviewHasTabs != has { overviewHasTabs = has } },
                             shownGroupChanged: { id in if overviewGroup != id { overviewGroup = id } },
                             open: openFromCard, done: closeOverview, newTab: newTabFromOverview,
                             startPage: startPageFromOverview)
                    .equatable()
                    .opacity(mode == .tabs ? 1 : Double(pinchProgress))
                    .animation(pinching ? nil : PoyoluMotion.fade, value: pinching)
                    .scrollDisabled(pinching)
                    .allowsHitTesting(mode == .tabs && !pinching)
                    .accessibilityHidden(mode != .tabs)
                swipeNeighbor
                pageLayer
                searchDim
                suggestions
                SpotPageMenu(size: size, insets: insets, barFrame: barFrame,
                             menuButtonX: buttonRect(.menu)?.midX ?? W - 40, onTop: onTop,
                             tint: barTint, ink: barInk)
                if pickingDistractions {
                    hidingBar
                } else {
                    Group {
                barButtons.modifier(ScrollChrome(tab: shrinks && mode == .page ? model.selectedWebTab : nil,
                                                top: onTop, compact: isCompact, reduced: simpleMotion, buttons: true))
                        cancelButton
                pill.modifier(ScrollChrome(tab: shrinks && mode == .page ? model.selectedWebTab : nil,
                                           top: onTop, compact: isCompact, reduced: simpleMotion, buttons: false))
                        historyPopover
                    }
                    .transition(reduceMotion ? .identity : .asymmetric(
                        insertion: .opacity.animation(.easeIn(duration: 0.12).delay(0.22)),
                        removal: .identity
                    ))
                }
                toastView
                SpotShareSheet(size: size)
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .allowsHitTesting(!settingsUp)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .coordinateSpace(.named("spot"))
            .onAppear { size = proxy.size }
            .onChange(of: proxy.size) { _, new in size = new }
        }
        .ignoresSafeArea()
        .background {
            // The real safe area, read where it isn't ignored.
            GeometryReader { proxy in
                Color.clear
                    .onAppear { insets = proxy.safeAreaInsets }
                    .onChange(of: proxy.safeAreaInsets) { _, new in insets = new }
            }
            .ignoresSafeArea(.keyboard)
        }
        .sheet(isPresented: $showProtection) {
            Group {
                if !simpleMotion, hasPage, !isCompact {
                    ProtectionDashboard()
                        .navigationTransition(.zoom(sourceID: "shield", in: shieldTransition))
                } else {
                    ProtectionDashboard()
                }
            }
            .modifier(ShieldPresentation())
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)
        }
        .modifier(PageTranslationHost(visible: mode == .page && !settingsUp))
        .animation(simpleMotion ? PoyoluMotion.fade : PoyoluMotion.card, value: mode)
        .animation(simpleMotion ? nil : Spot.pillMotion, value: isCompact)
        .animation(simpleMotion ? nil : PoyoluMotion.rearrange, value: pickingDistractions)
        .onChange(of: mode) { _, newMode in
            if newMode != .page { model.setHidingItems(false) }
        }
        .animation(simpleMotion ? nil : Spot.motion, value: hasStrip)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            keyboardChanged(note)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(simpleMotion ? nil : PoyoluMotion.resize) { keyboard = 0 }
        }
        .onChange(of: model.isShowingSearch) { _, showing in searchChanged(showing) }
        // A drag the system cancelled never reaches onEnded and used to leave
        // the pill pushed sideways over the bar's buttons, where it caught
        // their taps (··· opened the address field). Put it back.
        .onChange(of: pillDragging) { _, dragging in
            guard !dragging else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                if !pillDragging, pillDX != 0 || swipeDX != 0 {
                    withAnimation(Spot.pillMotion) { pillDX = 0; swipeDX = 0 }
                }
            }
        }
        .onChange(of: backdropHidden, initial: true) { _, hidden in coverBackdrop(hidden) }
        .onChange(of: browserPhase) { _, phase in
            if phase != .active { model.selectedWebTab?.endOverviewPinch() }
        }
        .onChange(of: trackingPose) { _, pose in
            if let pose { landingPose = pose }
            else if mode != .tabs { landingPose = nil }
        }
        .onChange(of: pinchProgress) { _, progress in
            if pinching { landingProgress = progress }
            else if mode != .tabs { landingProgress = 0 }
        }
        .onChange(of: model.isPrivateLocked) { _, locked in
            if locked {
                model.selectedWebTab?.endOverviewPinch()
                opening = nil
                waitingForThumbnail = nil
                flight = UUID()
                pageLanded = mode == .tabs
            }
        }
        .onChange(of: model.tabs.selectedID) { old, _ in
            if let old { model.webTab(for: old)?.endOverviewPinch() }
            if opening?.id != model.tabs.selectedID { opening = nil }
            model.selectedWebTab?.resetToolbar()
            compact = false
            histPop = false
        }
        .onChange(of: mode) { old, new in
            if new == .home && old != .search { replayStrip() }
            if new != .home { revealed = false }
            waitingForThumbnail = nil
            if new == .tabs {
                opening = nil
                let token = UUID()
                flight = token
                let id = model.tabs.selectedID
                withAnimation(simpleMotion ? nil : PoyoluMotion.card, completionCriteria: .logicallyComplete) {
                    landingPose = nil
                    landingProgress = 1
                } completion: {
                    guard flight == token, mode == .tabs else { return }
                    if id == model.tabs.selectedID, let tab = model.selectedWebTab,
                       tab.snapshot == nil, !simpleMotion, !tab.transitionFailed {
                        waitingForThumbnail = token
                    } else {
                        landPage(token)
                    }
                }
            } else {
                landingPose = nil
                landingProgress = 0
                if new != .page { opening = nil }
                if pageLanded { unland() }
            }
        }
        .onChange(of: waitingForThumbnail != nil && model.selectedWebTab?.snapshot != nil) { _, available in
            if available, let token = waitingForThumbnail { landPage(token) }
        }
        .task(id: waitingForThumbnail) {
            // Bound the wait if WebKit fails to return the first image.
            guard let token = waitingForThumbnail else { return }
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            landPage(token)
        }
        .background {
            if let webTab = model.selectedWebTab {
                SpotScrollWatcher(webTab: webTab) { down in
                    let next = shrinks && down
                    if next != compact { compact = next }
                }
            }
        }
        // Keep the glass controls in their original appearance. Only the
        // presentation's system indicators should follow the page surface.
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(pageStatusScheme)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Whether an opaque screen hides the whole background (the page
    /// itself, search over the page, or the Library).
    private var backdropHidden: Bool {
        let pinching = model.selectedWebTab?.isPinching == true
        // In the tab grid the page's own blurred picture covers it (when
        // the page has one).
        let gridCovers = gridShowsPage && model.selectedWebTab?.snapshot != nil
        return (mode == .page && !pinching && swipeDX == 0) || (mode == .search && searchFrom == .page) || gridCovers
            || model.isShowingLibrary || settingsUp || showProtection
    }

    /// Settings is open over this browser surface.
    private var settingsUp: Bool { model.isShowingSettings }

    /// Pauses the background once the covering screen has finished arriving,
    /// and resumes it at once when it starts to leave.
    private func coverBackdrop(_ hidden: Bool) {
        coverTask?.cancel()
        guard hidden else {
            if backdropCovered { backdropCovered = false }
            return
        }
        coverTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(simpleMotion ? 150 : 480))
            guard !Task.isCancelled, backdropHidden else { return }
            backdropCovered = true
        }
    }

    private var backgroundDim: Double {
        var dim = 0.0
        if mode == .search && searchFrom == .home { dim += 0.38 }
        if isPrivate && mode != .page { dim += 0.35 }
        return dim
    }

    // MARK: Geometry (from the mockup's 390 x 844 screen)

    private var W: CGFloat { size.width }
    private var H: CGFloat { size.height }
    private var bottomGap: CGFloat { max(insets.bottom, 12) }
    private var topRow: CGFloat { insets.top + 7 }

    /// The bar's row (one row) or its lower row (two rows).
    private var rowY: CGFloat { onTop ? topRow : H - bottomGap - 48 }

    /// The search bar's place: on top of the keyboard while typing.
    private var searchRect: CGRect {
        let y: CGFloat
        if onTop {
            y = topRow
        } else {
            let keys = keyboard > 0 ? keyboard : (awaitingKeyboard ? lastKeyboard : 0)
            y = keys > 0 ? H - keys - 10 - 52 : H - bottomGap - 50
        }
        return CGRect(x: 16, y: y, width: W - 88, height: 52)
    }

    private var homePillRect: CGRect {
        CGRect(x: 28, y: H / 2 + (hasStrip ? 38 : 118) - 28, width: W - 56, height: 56)
    }

    /// Where a closing page shrinks to on the start page.
    private var homeCardRect: CGRect {
        CGRect(x: W / 2 - 50, y: H / 2 + 98, width: 100, height: 124)
    }

    private var bar: SpotBarLayout {
        SpotBarLayout(width: W - 32, kinds: config.barKinds, twoRows: config.twoRows)
    }

    private var pageBarRect: CGRect {
        let layout = bar
        if isCompact {
            return CGRect(x: W / 2 - 75, y: onTop ? insets.top + 3 : H - bottomGap - 30, width: 150, height: 30)
        }
        if layout.twoRows {
            let y = onTop ? topRow : rowY - 54
            return CGRect(x: 16, y: y, width: layout.pillWidth, height: 44)
        }
        return CGRect(x: 16 + layout.x(.pill), y: rowY, width: layout.pillWidth, height: 48)
    }

    /// The whole navigation bar (both rows when it has two), for the ···
    /// menu to sit on.
    private var barFrame: CGRect {
        let top: CGFloat
        let bottom: CGFloat
        if onTop {
            top = topRow
            bottom = bar.twoRows ? topRow + 52 + 48 : topRow + 48
        } else {
            top = bar.twoRows ? rowY - 54 : rowY
            bottom = rowY + 48
        }
        return CGRect(x: 16, y: top, width: W - 32, height: bottom - top)
    }

    private func buttonRect(_ kind: ToolbarItemKind) -> CGRect? {
        let layout = bar
        guard layout.contains(kind) else { return nil }
        let y = layout.twoRows ? (onTop ? topRow + 52 : rowY) : rowY
        return CGRect(x: 16 + layout.x(kind), y: y, width: 48, height: 48)
    }

    private var pillRect: CGRect {
        switch mode {
        case .home: homePillRect
        case .search: searchRect
        case .page, .tabs: pageBarRect
        }
    }

    // MARK: Keyboard and search

    private func keyboardChanged(_ note: Notification) {
        guard let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else { return }
        let height = max(0, UIScreen.main.bounds.height - end.minY)
        withAnimation(simpleMotion ? nil : PoyoluMotion.resize) {
            keyboard = height
            if height > 0 {
                lastKeyboard = height
                awaitingKeyboard = false
            }
        }
    }

    private func searchChanged(_ showing: Bool) {
        if showing {
            searchFrom = hasPage ? .page : .home
            query = searchFrom == .page ? (model.selectedWebTab?.url?.absoluteString ?? "") : ""
            if model.startWithCommands {
                model.startWithCommands = false
                query = ">"
                selection = nil
            } else {
                selection = query.isEmpty ? nil : TextSelection(range: query.startIndex..<query.endIndex)
            }
            awaitingKeyboard = !onTop
            // The keyboard rises with the bar, not after it.
            fieldFocused = true
        } else {
            fieldFocused = false
            awaitingKeyboard = false
            discardDraftTab()
        }
    }

    /// Search was cancelled on a tab that + opened: close it and go back
    /// to the grid on the tab that was current.
    private func discardDraftTab() {
        guard let draft = draftTab else { return }
        draftTab = nil
        guard let previous = draft.previous, model.tabs.tab(previous) != nil,
              model.tabs.selectedID == draft.id, model.tabs.tab(draft.id)?.url == nil else { return }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            transition = .fade
            model.close(draft.id, keepPrivateMode: false)
            model.select(previous)
        }
        // Back to the grid on the section + was pressed in (Private stays
        // Private even when the tab it returns to is a normal one).
        model.overviewSection = draft.section
        withAnimation(Spot.motion) { model.isShowingTabSwitcher = true }
    }

    private func startSearch() {
        withAnimation(simpleMotion ? nil : PoyoluMotion.present) { model.isShowingSearch = true }
    }

    private func cancelSearch() {
        fieldFocused = false
        withAnimation(simpleMotion ? nil : PoyoluMotion.dismiss) { model.isShowingSearch = false }
    }

    private func submit(_ text: String? = nil) {
        let typed = (text ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        if typed.hasPrefix(">") {
            guard typed != ">" else { return }
            if let run = suggestionRows.first?.run { performCommand(run) }
            else { model.showToast("No matching command") }
            return
        }
        draftTab = nil
        fieldFocused = false
        let from = searchRect
        if searchFrom == .home {
            transition = .zoom(from)
        }
        withAnimation(Spot.pillMotion) {
            model.submitAddress(typed)
            model.isShowingSearch = false
        }
    }

    private func go(_ url: URL) {
        draftTab = nil
        fieldFocused = false
        if searchFrom == .home { transition = .zoom(searchRect) }
        withAnimation(Spot.pillMotion) {
            model.load(url)
            model.isShowingSearch = false
        }
    }

    // MARK: Navigation

    /// Exchange the live view and the thumbnail in one transaction.
    private func landPage(_ token: UUID) {
        guard flight == token, mode == .tabs else { return }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            waitingForThumbnail = nil
            pageLanded = true
        }
    }

    private func unland() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { pageLanded = false }
    }

    /// A tab card was tapped: its page grows out of the card. A different
    /// tab is switched to first, unseen, so the page starts from its own card.
    private func openFromCard(_ id: UUID, _ rect: CGRect) {
        guard let record = model.tabs.tab(id), !record.isPrivate || !model.isPrivateLocked else { return }
        let token = UUID()
        waitingForThumbnail = nil
        flight = token
        let image = model.webTab(for: id)?.snapshot ??
            (record.isPrivate ? nil : PageShots.shared.image(for: record.url, profileID: record.profileID))
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            if !rect.isEmpty { cardFrames[id] = rect }
            landingProgress = 1
            opening = CardCover(id: id, token: token, image: image, host: AddressResolver.displayHost(for: record.url))
            pageLanded = false
            transition = .fade
            if id != model.tabs.selectedID { model.select(id) }
            model.isShowingTabSwitcher = true
        }
        DispatchQueue.main.async {
            guard token == flight, model.tabs.selectedID == id, model.isShowingTabSwitcher else { return }
            withAnimation(simpleMotion ? PoyoluMotion.fade : PoyoluMotion.card) {
                model.isShowingTabSwitcher = false
            }
        }
    }

    private func closeOverview(_ section: TabSection) {
        unland()
        withAnimation(Spot.motion) {
            switch section {
            case .privateTabs:
                if model.selectedMode == .private {
                    model.isShowingTabSwitcher = false
                } else if let last = model.tabs.tabs(in: .private).last {
                    model.select(last.id)
                } else {
                    model.newTab(mode: .private, focus: false)
                }
            case .space(let id):
                if model.selectedMode == .normal && model.spaces.currentID == id {
                    model.isShowingTabSwitcher = false
                } else {
                    model.switchSpace(id)
                }
            }
        }
    }

    private func startPageFromOverview(_ section: TabSection) {
        unland()
        transition = .fade
        switch section {
        case .privateTabs: switchHomeSpace(to: .privateTabs, edge: .trailing)
        case .space(let id): switchHomeSpace(to: .space(id), edge: .trailing)
        }
    }

    /// + in the tab grid: a new tab, straight into typing an address with
    /// the keyboard up (no start-page card is left behind if cancelled).
    private func newTabFromOverview(_ section: TabSection) {
        unland()
        transition = .fade
        let previous = model.tabs.selectedID
        withAnimation(Spot.motion) {
            switch section {
            case .privateTabs: model.newTab(mode: .private, focus: false)
            case .space(let id):
                // Choosing an empty group already opened its start page:
                // type on that one rather than leave a spare behind.
                if let selected = model.selectedTab, selected.mode == .normal, selected.url == nil,
                   selected.profileID == model.profiles.preferredID,
                   model.spaces.spaceID(for: selected.id) == id {
                    model.spaces.setCurrent(id)
                } else {
                    model.spaces.setCurrent(id)
                    model.newTab(mode: .normal, focus: false)
                }
            }
            model.isShowingTabSwitcher = false
        }
        if let id = model.tabs.selectedID, id != previous {
            draftTab = (id, previous, section)
        }
        withAnimation(simpleMotion ? nil : PoyoluMotion.present) { model.isShowingSearch = true }
    }

    /// Opens a fresh tab on the start page; the page shrinks away into it.
    private func goHome(private wantsPrivate: Bool = false) {
        transition = .zoom(homeCardRect)
        DispatchQueue.main.async {
            withAnimation(Spot.motion) {
                model.newTab(mode: wantsPrivate ? .private : model.selectedMode, focus: false)
            }
        }
    }

    /// The tabs a swipe on the bar moves between: this group's pages (and
    /// the current tab).
    private var swipeTabs: [TabRecord] {
        let selected = model.tabs.selectedID
        return model.sectionTabs.filter { $0.url != nil || $0.id == selected }
    }

    /// The tab a swipe would land on: +1 the next, -1 the previous. Nil
    /// past the last tab (a new tab, as in Safari) or before the first.
    private func swipeTarget(_ step: Int) -> TabRecord? {
        let tabs = swipeTabs
        guard let index = tabs.firstIndex(where: { $0.id == model.tabs.selectedID }),
              tabs.indices.contains(index + step) else { return nil }
        return tabs[index + step]
    }

    /// Lets go of a swipe: far or fast enough, the page slides away and the
    /// next tab (or a new one, past the last) takes its place; otherwise it
    /// springs back.
    private func finishSwipe(_ dx: CGFloat, predicted: CGFloat) {
        let step = dx < 0 ? 1 : -1
        let target = swipeTarget(step)
        let far = abs(dx) > W * 0.28 || (abs(predicted) > W * 0.55 && predicted * dx > 0)
        guard far, target != nil || step > 0 else {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                swipeDX = 0
                pillDX = 0
            }
            return
        }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.92), completionCriteria: .logicallyComplete) {
            swipeDX = step > 0 ? -(W + Self.swipeGap) : W + Self.swipeGap
            pillDX = 0
        } completion: {
            // The next tab's page takes over from its picture where it
            // already is: no second animation.
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                transition = .fade
                if let target {
                    model.select(target.id)
                } else {
                    model.newTab(mode: model.selectedMode, focus: false)
                }
                swipeDX = 0
            }
        }
    }

    private static let swipeGap: CGFloat = 14

    /// The tab sliding in beside the page during a swipe on the bar: its
    /// picture, or a new tab's start page past the last tab.
    @ViewBuilder private var swipeNeighbor: some View {
        if mode == .page, swipeDX != 0 {
            let step = swipeDX < 0 ? 1 : -1
            let target = swipeTarget(step)
            if target != nil || step > 0 {
                ZStack {
                    if let tab = target, tab.url != nil {
                        let live = model.webTab(for: tab.id)?.snapshot
                        Spot.pageBackground
                        PagePicture(url: live == nil ? tab.url : nil, snapshot: live, profileID: tab.profileID, isPrivate: tab.isPrivate)
                    } else {
                        // A new tab: the start page, over the real background.
                        VStack(spacing: 14) {
                            PoyoluLogo().frame(width: 46, height: 46)
                            Text("New Tab")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                    }
                }
                .frame(width: W, height: H)
                .clipShape(RoundedRectangle(cornerRadius: 40, style: .continuous))
                .offset(x: (step > 0 ? W + Self.swipeGap : -(W + Self.swipeGap)) + swipeDX)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func switchTab(_ step: Int) {
        let tabs = model.sectionTabs
        guard let index = tabs.firstIndex(where: { $0.id == model.tabs.selectedID }) else { return }
        let next = index + step
        guard tabs.indices.contains(next) else {
            withAnimation(Spot.pillMotion) { pillDX = 0 }
            model.showToast(step > 0 ? "Last tab in this group" : "First tab in this group")
            return
        }
        transition = .slide(step)
        DispatchQueue.main.async {
            withAnimation(Spot.motion) {
                pillDX = 0
                model.select(tabs[next].id)
            }
        }
    }

    private func showTabs() {
        model.selectedWebTab?.captureSnapshot(force: true)
        withAnimation(Spot.motion) { model.isShowingTabSwitcher = true }
    }

    private func perform(_ kind: ToolbarItemKind) {
        histPop = false
        switch kind {
        case .back: model.goBack()
        case .forward: model.goForward()
        case .tabs: showTabs()
        case .menu: withAnimation(Spot.motion) { model.isShowingPageMenu.toggle() }
        case .share: withAnimation(Spot.motion) { model.isShowingShare = true }
        case .reload: model.reloadOrStop()
        default: model.perform(kind)
        }
    }

    private func runGesture(up: Bool) {
        if up {
            switch config.upSwipeAction {
            case .tabOverview: showTabs()
            case .pageMenu: withAnimation(Spot.motion) { model.isShowingPageMenu = true }
            case .newTab: goHome()
            case .off: break
            }
        } else {
            switch config.holdAction {
            case .copyLink: model.copySelectedLink()
            case .editAddress: startSearch()
            case .reload: model.reloadOrStop()
            case .off: break
            }
        }
    }

    private func replayStrip() {
        stripIn = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.9)) { stripIn = true }
        }
    }

    // MARK: Start page

    private var homeLayer: some View {
        let visible = mode == .home || (mode == .search && searchFrom == .home)
        return ZStack(alignment: .topLeading) {
            Color.clear
            if model.sectionTabs.contains(where: { $0.url != nil }) {
                Button(action: showTabs) {
                    SpotTabCount(count: model.sectionTabs.filter { $0.url != nil }.count, side: 18)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(SinkButtonStyle())
                .spotGlass(Circle(), tint: background == StartBackground.spotlight.rawValue ? Spot.darkGlass : nil)
                .accessibilityLabel("Show tabs")
                .place(CGRect(x: 20, y: insets.top + 11, width: 44, height: 44))
                .opacity(revealed ? 1 : 0)
                .offset(y: revealed ? 0 : -80)
                .allowsHitTesting(revealed)
            }
            if model.selectedMode == .normal {
                ProfileDropdown(style: .capsule)
                .frame(maxWidth: max(1, W - 155))
                .position(x: W / 2, y: insets.top + 33)
                .opacity(revealed ? 1 : 0)
                .allowsHitTesting(revealed)
            }
            SpotCircleButton(symbol: "gearshape", label: "Settings", size: 44, iconSize: 20,
                             tint: background == StartBackground.spotlight.rawValue ? Spot.darkGlass : nil) {
                withAnimation(Spot.motion) { model.isShowingSettings = true }
            }
            .place(CGRect(x: W - 64, y: insets.top + 11, width: 44, height: 44))
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : -80)
            .allowsHitTesting(revealed)

            hero
                .frame(width: W)
                .position(x: W / 2, y: H / 2 + (hasStrip ? -228 : -148) + 80)
                .opacity(mode == .home ? 1 : 0)
                .offset(y: mode == .home ? 0 : -28)
                .scaleEffect(mode == .home ? 1 : 0.96)

            SpotTabStrip(tabs: showsStrip ? stripTabs : [], active: mode == .home && hasStrip && !backdropCovered && !settingsUp, open: { id, rect in
                transition = .zoom(rect)
                DispatchQueue.main.async { withAnimation(Spot.motion) { model.select(id) } }
            })
            .frame(width: W, height: 176)
            .offset(x: stripIn ? 0 : W * 1.1)
            .opacity(stripIn ? 1 : 0)
            .position(x: W / 2, y: H / 2 + 98 + 88)
            .opacity(mode == .home && hasStrip ? 1 : 0)
            .offset(y: hasStrip ? 0 : 30)
            .allowsHitTesting(mode == .home && hasStrip)
        }
        .frame(width: W, height: H)
        .offset(x: simpleMotion ? 0 : homeDrag)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 16)
                .updating($homeDrag) { value, progress, transaction in
                    let dx = value.translation.width
                    let y = value.startLocation.y - (H / 2 + 98)
                    guard mode == .home, !simpleMotion, !(hasStrip && (0...176).contains(y)),
                          abs(dx) > abs(value.translation.height) * 1.5 else { return }
                    transaction.animation = nil
                    progress = min(W * 0.38, max(-W * 0.38, dx * 0.62))
                }
                .onChanged { value in
                    let dy = value.translation.height
                    guard mode == .home, abs(dy) > abs(value.translation.width) else { return }
                    if dy > 24, !revealed { withAnimation(Spot.motion) { revealed = true } }
                    if dy < -24, revealed { withAnimation(Spot.motion) { revealed = false } }
                }
                .onEnded { value in
                    // Avoid switching mode during a drag that starts on the optional tab cards.
                    let stripY = value.startLocation.y - (H / 2 + 98)
                    guard mode == .home, !settingsUp, !model.isShowingLibrary,
                          !(hasStrip && (0...176).contains(stripY)) else { return }
                    let from: StartPageSwipe = isPrivate ? .privateTabs : .space(model.spaces.currentID)
                    let dx = value.translation.width * 0.75 + value.predictedEndTranslation.width * 0.25
                    let dy = value.translation.height
                    guard let target = StartPageSwipe.target(from: from, spaces: model.spaces.spaces.map(\.id),
                                                            horizontal: dx, vertical: dy) else { return }
                    switchHomeSpace(to: target, edge: dx < 0 ? .trailing : .leading)
                })
        // Pinch in for the tab grid, as on a page.
        .simultaneousGesture(
            MagnifyGesture()
                .onEnded { value in
                    if value.magnification < 0.8 { showTabs() }
                })
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(mode == .home)
        .accessibilityHidden(!visible)
    }

    private var spaceName: String {
        let name = model.spaces.space(model.spaces.currentID)?.name.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? "Welcome to" : name
    }

    /// Keep the user on a start page rather than reopening a website in
    /// the destination. The browser's existing Private lock still applies.
    private func switchHomeSpace(to target: StartPageSwipe, edge: Edge) {
        spaceSwipe = edge
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : Spot.motion) {
            switch target {
            case .privateTabs:
                model.showPrivateStartPage()
            case .space(let id):
                model.spaces.setCurrent(id)
                if let blank = model.tabsInSpace(id).last(where: {
                    $0.url == nil && $0.profileID == model.profiles.preferredID
                }) {
                    model.select(blank.id)
                } else {
                    model.newTab(mode: .normal, focus: false)
                }
            }
        }
    }

    /// Poyolu's mark, the Space's name and "Poyolu".
    private var hero: some View {
        VStack(spacing: 0) {
            if showsWelcome {
                PoyoluLogo()
                    .frame(width: 46, height: 46)
                Color.clear.frame(height: 30)
                // The current Space's name; swipe sideways for the next one.
                Text(isPrivate ? "Private tab" : spaceName)
                    .font(.system(size: 24, weight: .bold))
                    .tracking(-0.24)
                    .foregroundStyle(.white.opacity(0.42))
                    .lineLimit(1)
                    .id(isPrivate ? "private" : spaceName)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: spaceSwipe).combined(with: .opacity),
                                            removal: .move(edge: spaceSwipe == .trailing ? .leading : .trailing)
                                                .combined(with: .opacity)))
                Text("Poyolu")
                    .font(.system(size: 56, weight: .heavy))
                    .tracking(-1.7)
                    .foregroundStyle(.white)
                    .padding(.top, -4)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Page

    /// The live page. Going to the tab grid it flies, still live, into its
    /// own card (clipped to the card's shape) and only then hands over to
    /// the card, so there is only ever one window on screen, as in Safari.
    /// A pinch moves the same window, so letting go continues the motion.
    private var pageLayer: some View {
        let selectedID = model.tabs.selectedID
        _ = flyingCardMoves
        let measured = selectedID.flatMap { cardFrames[$0] }
        let visible = measured?.intersects(CGRect(origin: .zero, size: size)) == true
        let inTabs = mode == .tabs
        let pose = inTabs ? landingPose : trackingPose
        let zoom = visible && !simpleMotion
        let card = zoom ? (measured ?? .zero) : CGRect(origin: .zero, size: size)
        let k = max(card.width / max(W, 1), 0.01)
        let progress = inTabs ? landingProgress : pinchProgress
        let travel = zoom ? progress : 0
        let scale = pose?.scale ?? (1 + (k - 1) * travel)
        let offset = pose?.offset ?? CGSize(width: card.minX * travel + (mode == .page && !pinching ? swipeDX : 0),
                            height: card.minY * travel)
        let radius: CGFloat = pose != nil ? 22 * progress / scale :
            (swipeDX != 0 && !pinching ? 40 : min(22, card.width / 5) / k * travel)
        return ZStack {
            if let webTab = model.selectedWebTab, W > 0, H > 0 {
                WebViewHost(webView: webTab.webView, clearance: pageInsets,
                            background: webTab.pageSurface, pinch: webTab.pagePinch)
                    .id(selectedID)
                    .transition(pageTransition)
                if let cover = opening, cover.id == selectedID, !webTab.transitionFailed,
                   !(isPrivate && model.isPrivateLocked) {
                    CardHandoff(tab: webTab, cover: cover, visible: mode == .page) {
                        guard opening?.token == cover.token else { return }
                        withAnimation(PoyoluMotion.fade) { opening = nil }
                    }.id(cover.token)
                }
            }
        }
        .frame(width: W, height: H, alignment: .topLeading)
        .frame(width: W, height: pose != nil ? H : H + (card.height / k - H) * travel, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .shadow(color: .black.opacity(simpleMotion ? 0 : 0.28 * travel), radius: 30, y: 16)
        .scaleEffect(scale, anchor: .topLeading)
        .offset(offset)
        .frame(width: W, height: H, alignment: .topLeading)
        .opacity(pageLanded ? 0 : (zoom || pose != nil ? 1 : 1 - Double(progress)))
        .animation(pinching || inTabs ? nil : (simpleMotion ? PoyoluMotion.fade : PoyoluMotion.card),
                   value: pinching)
        .allowsHitTesting(mode == .page)
        .accessibilityHidden(mode == .tabs || mode == .home)
    }

    private var pageStatusScheme: ColorScheme {
        guard mode == .page, !settingsUp, !model.isShowingLibrary,
              let tab = model.selectedWebTab else { return .dark }
        return tab.pageSurface.prefersDarkInk ? .light : .dark
    }

    /// Whether the tab grid shows the current page, blurred, behind it.
    /// Not for an empty group, and not for a group given its own colour:
    /// that one shows its coloured Haze, as its start page does.
    private var gridShowsPage: Bool {
        guard mode == .tabs, overviewHasTabs else { return false }
        // Private tabs on show: only a Private page belongs behind them.
        if overviewGroup == nil, model.selectedMode != .private { return false }
        if let id = overviewGroup, model.spaces.space(id)?.tinted == true { return false }
        // Another group's page doesn't belong behind this group's tabs.
        if let id = overviewGroup, model.selectedMode == .normal,
           let selected = model.tabs.selectedID, model.spaces.spaceID(for: selected) != id { return false }
        return true
    }

    /// Behind a pinched page and the tab grid: the page itself, blurred
    /// and darkened, as Safari does.
    @ViewBuilder private var pageBackdrop: some View {
        let pinching = (model.selectedWebTab?.pinchScale ?? 1) < 1
        // An empty group in the grid shows the plain background, not
        // another group's page.
        let on = model.selectedWebTab != nil && (gridShowsPage || (mode == .page && pinching))
        if !simpleMotion, !reduceTransparency, let shot = model.selectedWebTab?.snapshot {
            Image(uiImage: shot)
                .resizable()
                .scaledToFill()
                .frame(width: W, height: H)
                .blur(radius: 18, opaque: true)
                // Private browsing is black and white only.
                .saturation(model.selectedMode == .private ? 0 : 1)
                .overlay(Color.black.opacity(0.32))
                .clipped()
                .opacity(on ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var pageInsets: UIEdgeInsets {
        let controls = pickingDistractions
            ? CGRect(x: 14, y: hidingBarY - 27, width: W - 28, height: 54)
            : (isCompact ? pageBarRect : barFrame)
        let vertical = PageClearance(height: H, safeTop: insets.top, safeBottom: insets.bottom,
                                     toolbar: controls, onTop: onTop && !pickingDistractions,
                                     keyboard: mode == .page ? keyboard : 0)
        return UIEdgeInsets(top: vertical.top, left: max(0, insets.leading),
                            bottom: vertical.bottom, right: max(0, insets.trailing))
    }

    /// The point to scale about so the full page lands on `rect`.
    private func zoomAnchor(for rect: CGRect, scale k: CGFloat) -> UnitPoint {
        guard k < 0.999 else { return .center }
        let ax = rect.minX / (1 - k)
        let ay = rect.minY / (1 - k)
        return UnitPoint(x: ax / max(W, 1), y: ay / max(H, 1))
    }

    private var pageTransition: AnyTransition {
        if simpleMotion { return .opacity }
        switch transition {
        case .zoom(let rect):
            let k = rect.width / max(W, 1)
            return .modifier(active: ZoomTo(scale: k, anchor: zoomAnchor(for: rect, scale: k), hidden: true),
                             identity: ZoomTo(scale: 1, anchor: .center, hidden: false))
        case .slide(let step):
            return .asymmetric(insertion: .move(edge: step > 0 ? .trailing : .leading),
                               removal: .move(edge: step > 0 ? .leading : .trailing))
        case .fade:
            return .opacity
        }
    }

    // MARK: Search

    @ViewBuilder private var searchDim: some View {
        if mode == .search && searchFrom == .page {
            ZStack {
                if !reduceTransparency && !saving { Rectangle().fill(.ultraThinMaterial) }
                Color.black.opacity(reduceTransparency ? 0.85 : 0.4)
            }
            .frame(width: W, height: H)
            .transition(.opacity)
            .onTapGesture(perform: cancelSearch)
        }
    }

    private func performCommand(_ action: () -> Void) {
        fieldFocused = false
        if let draft = draftTab, model.tabs.tab(draft.id)?.url == nil,
           let previous = draft.previous, model.tabs.tab(previous)?.mode == model.selectedMode {
            model.close(draft.id, keepPrivateMode: false)
            model.select(previous)
        }
        draftTab = nil
        model.isShowingSearch = false
        action()
    }

    private func commandRows(_ term: String) -> [SpotSuggestion] {
        var results: [SpotSuggestion] = []
        func add(_ title: String, _ symbol: String, _ action: @escaping () -> Void) {
            guard term.isEmpty || title.localizedCaseInsensitiveContains(term) else { return }
            results.append(SpotSuggestion(id: .command(symbol), title: title, subtitle: "Command", url: nil,
                                          symbol: symbol, color: .indigo, run: action))
        }
        add("Smart paste & redirect preview", "doc.on.clipboard") { model.browserTool = .paste }
        if model.selectedMode == .normal {
            add("Session snapshots", "square.stack") { model.browserTool = .sessions }
            add("History", "clock") { model.showLibrary(.history) }
        }
        add("Show tabs", "square.on.square") { model.showTabOverview() }
        add("Bookmarks", "book") { model.showLibrary(.bookmarks) }
        add("Downloads", "arrow.down.circle") { model.showLibrary(.downloads) }
        add("New tab", "plus") { model.newTab(mode: model.selectedMode, focus: false) }
        if hasPage {
            add("Copy link", "link") { model.copySelectedLink() }
            add("Find in page", "magnifyingglass") { model.findInPage() }
            add("Reader", "text.alignleft") { model.showReader() }
            add("Reload or stop", "arrow.clockwise") { model.reloadOrStop() }
        }
        let entries = term.isEmpty ? SettingsIndex.entries : SettingsIndex.matches(term)
        for entry in entries {
            results.append(SpotSuggestion(id: .setting(entry.id), title: entry.title, subtitle: "Settings · " + entry.detail,
                                          url: nil, symbol: "gearshape", color: .gray, run: {
                model.settingsStart = entry.pane
                model.isShowingSettings = true
            }))
        }
        return results
    }

    private var suggestionRows: [SpotSuggestion] {
        guard mode == .search else { return [] }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.hasPrefix(">") {
            return commandRows(String(needle.dropFirst()).trimmingCharacters(in: .whitespaces))
        }
        if needle.isEmpty {
            return [SpotSuggestion(id: .commands, title: "Commands", subtitle: "Type > for actions and settings",
                                   url: nil, symbol: "command", color: .indigo),
                    SpotSuggestion(id: .clipboard, title: "Smart paste", subtitle: "Inspect a link or search copied text",
                                   url: nil, symbol: "doc.on.clipboard", color: .blue,
                                   run: { model.browserTool = .paste })]
        }
        var rows: [SpotSuggestion] = []
        // A sum typed in the bar is worked out as you type.
        if let value = Calculator.evaluate(needle) {
            let answer = Calculator.format(value)
            rows.append(SpotSuggestion(id: .calculator, title: "= \(answer)", subtitle: "\(needle) · Tap to copy", url: nil,
                                       symbol: "equal", color: Color(red: 1, green: 0.62, blue: 0.2).opacity(0.85),
                                       answer: answer))
        }
        rows.append(SpotSuggestion(id: .search, title: "Search for “\(needle)”", subtitle: model.settings.searchEngine.displayName,
                                   url: nil, symbol: "magnifyingglass", color: Color.white.opacity(0.18)))
        var seen = Set<URL>()
        func add(_ title: String, _ url: URL?, _ label: String, _ symbol: String, id: UUID? = nil) {
            guard let url, !seen.contains(url),
                  title.localizedCaseInsensitiveContains(needle) || url.absoluteString.localizedCaseInsensitiveContains(needle)
            else { return }
            seen.insert(url)
            let host = AddressResolver.displayHost(for: url)
            var row = SpotSuggestion(id: .destination(url), title: title.isEmpty ? host : title, subtitle: "\(label) · \(host)",
                                     url: url, symbol: symbol, color: .clear, privateTabID: isPrivate ? id : nil)
            if let id { row.run = { model.select(id) } }
            rows.append(row)
        }
        let normal = model.selectedMode == .normal
        let tabs = normal ? model.activeNormalTabs : model.sectionTabs
        for tab in tabs where tab.id != model.tabs.selectedID {
            let space = normal ? model.spaces.space(model.spaces.spaceID(for: tab.id))?.name : nil
            add(tab.displayTitle, tab.url, space.map { "Switch to tab · " + $0 } ?? "Switch to tab", "square.on.square", id: tab.id)
            if seen.count >= 5 { break }
        }
        if normal {
            let spaces = Set(model.spaces.spaces.map(\.id))
            for item in model.bookmarks.bookmarks where spaces.contains(item.spaceID) {
                add(item.title, item.url, "Bookmark", "book")
                if seen.count >= 10 { break }
            }
        }
        for pin in model.essentials.pins {
            add(pin.title, pin.url, "Essential", "pin")
            if seen.count >= 13 { break }
        }
        if normal && historyTerm == needle {
            for entry in historyResults {
                add(entry.title, entry.url, "History", "clock")
            }
        }
        if needle.count >= 2 && needle.count <= 48 && !needle.contains("://") {
            rows.insert(contentsOf: commandRows(needle).prefix(3), at: 1)
        }
        return rows
    }

    private var suggestions: some View {
        let rows = suggestionRows
        let historyQuery = mode == .search && !isPrivate
            ? query.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let top = onTop ? searchRect.maxY + 12 : insets.top
        let bottom = onTop ? H - max(keyboard, insets.bottom) : searchRect.minY - 12
        let room = max(0, bottom - top)
        let shown = !rows.isEmpty && room >= 88
        let anchor: UnitPoint = onTop ? .top : .bottom
        return ZStack(alignment: onTop ? .top : .bottom) {
            if shown {
                SuggestionPanel(rows: rows, query: query, onTop: onTop, available: room,
                                select: selectSuggestion)
                    .padding(.horizontal, PoyoluSpacing.screen)
                    .transition(simpleMotion ? .opacity : .scale(scale: 0.95, anchor: anchor).combined(with: .opacity))
            }
        }
        .frame(width: W, height: room, alignment: onTop ? .top : .bottom)
        .position(x: W / 2, y: top + room / 2)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
        .animation(simpleMotion ? PoyoluMotion.fade : (shown ? PoyoluMotion.present : PoyoluMotion.dismiss),
                   value: shown)
        .task(id: historyQuery) {
            if historyQuery.isEmpty || historyQuery.hasPrefix(">") {
                historyTerm = ""
                historyResults = []
                return
            }
            // Don't scan up to 10,000 visits on every keyboard frame.
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, !isPrivate else { return }
            let history = model.history
            let lookup = Task.detached(priority: .userInitiated) {
                history.search(historyQuery, limit: 5)
            }
            let matches = await withTaskCancellationHandler {
                await lookup.value
            } onCancel: {
                lookup.cancel()
            }
            guard !Task.isCancelled, !isPrivate, mode == .search,
                  historyQuery == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            historyResults = matches
            historyTerm = historyQuery
        }
    }

    private func selectSuggestion(_ row: SpotSuggestion) {
        if let action = row.run { performCommand(action) }
        else if row.id == .commands { query = ">"; selection = nil }
        else if let answer = row.answer {
            UIPasteboard.general.string = answer
            model.showToast("Copied \(answer)")
        } else if let url = row.url { go(url) } else { submit() }
    }

    private var cancelButton: some View {
        let on = mode == .search
        let rect = CGRect(x: W - 64, y: searchRect.minY, width: 52, height: 52)
        return SpotCircleButton(symbol: "xmark", label: "Cancel search", size: 52, iconSize: 17, weight: .bold,
                                action: cancelSearch)
            .scaleEffect(on ? 1 : 0.6)
            .opacity(on ? 1 : 0)
            .place(rect)
            .allowsHitTesting(on)
    }

    // MARK: The bar

    private var barTint: Color? {
        if isPrivate { return Color(red: 0.08, green: 0.08, blue: 0.094).opacity(0.82) }
        guard mode == .page else { return nil }
        if siteBar.tint ?? config.matchesSiteColor, let color = model.selectedWebTab?.siteColor {
            return Color(uiColor: color).opacity(0.88)
        }
        return config.darkGlass ? Color(red: 0.16, green: 0.16, blue: 0.18).opacity(0.68) : nil
    }

    /// The bar's icon and text colour, the same for every piece: dark on
    /// light glass, white on dark glass, so nothing fades into the glass.
    private var barInk: Color {
        guard mode == .page, !isPrivate else { return .white }
        let color = model.selectedWebTab?.siteColor
        let tinted = siteBar.tint ?? config.matchesSiteColor
        if tinted, let color { return color.prefersDarkInk ? Color.black.opacity(0.85) : .white }
        if config.darkGlass || reduceTransparency { return .white }
        // Clear glass shows the page through it: follow the page's colour.
        return color?.prefersDarkInk == true ? Color.black.opacity(0.85) : .white
    }

    private var barButtons: some View {
        let kinds = Self.barKinds
        return ZStack(alignment: .topLeading) {
            ForEach(kinds) { kind in
                let rect = buttonRect(kind)
                let on = mode == .page && !isCompact && rect != nil
                let home = rect ?? CGRect(x: W / 2 - 24, y: rowY, width: 48, height: 48)
                // Shrinking, as in Safari: each button slides into the small
                // address pill and fades, rather than drifting away from it.
                let merged = CGRect(x: W / 2 + (home.midX - W / 2) * 0.35 - 24, y: pageBarRect.midY - 24,
                                    width: 48, height: 48)
                barButton(kind)
                    .scaleEffect(on ? 1 : 0.4)
                    .opacity(on ? 1 : 0)
                    .place(isCompact && rect != nil ? merged : home)
                    .allowsHitTesting(on)
                    .accessibilityHidden(!on)
            }
        }
        .frame(width: W, height: H, alignment: .topLeading)
        .animation(simpleMotion ? nil : Spot.pillMotion, value: config)
    }

    @ViewBuilder private func barButton(_ kind: ToolbarItemKind) -> some View {
        let enabled = kind != .back || model.selectedWebTab?.canGoBack == true
        Button { perform(kind) } label: {
            Group {
                if kind == .tabs {
                    SpotTabCount(count: model.sectionTabs.filter { $0.url != nil }.count)
                } else {
                    let open = kind == .menu && model.isShowingPageMenu
                    Image(systemName: kind == .menu ? (open ? "xmark" : "ellipsis") : kind.symbol)
                        .font(.system(size: kind == .menu && !open ? 20 : 19, weight: kind == .menu ? .heavy : .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .foregroundStyle(barInk)
            .opacity(kind == .forward && model.selectedWebTab?.canGoForward != true ? 0.4 : (enabled ? 1 : 0.4))
            .frame(width: 48, height: 48)
            .contentShape(Circle())
        }
        .buttonStyle(SinkButtonStyle())
        .spotGlass(Circle(), tint: barTint)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
            if kind == .back, model.selectedWebTab?.canGoBack == true {
                withAnimation(Spot.motion) { histPop = true }
            }
        })
        .accessibilityLabel(kind.barTitle)
    }

    // MARK: The pill

    private var pill: some View {
        let rect = pillRect
        let searching = mode == .search
        let visible = mode != .tabs
        return ZStack {
            // Start page: the invitation.
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold))
                Text("Search or enter website").font(.system(size: 17))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white.opacity(0.78))
            .padding(.horizontal, 20)
            .opacity(mode == .home ? 1 : 0)

            // On a page: the site.
            HStack(spacing: 6) {
                Image(systemName: isPrivate ? "eyeglasses" : "lock.fill")
                    .font(.system(size: isCompact ? 9 : 11, weight: .bold))
                Text(address)
                    .font(.system(size: isCompact ? 12 : 15, weight: .semibold))
                    .lineLimit(1)
                // The site's remembered zoom, when it isn't 100%.
                if !isCompact, let zoom = model.selectedSitePreferences.zoom, abs(zoom - 1) > 0.01 {
                    Text("\(Int((zoom * 100).rounded()))%")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Capsule().fill(barInk.opacity(0.16)))
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("Zoom \(Int((zoom * 100).rounded())) percent")
                }
            }
            .animation(.easeOut(duration: 0.2), value: model.selectedSitePreferences.zoom)
            .foregroundStyle(barInk)
            // Room on both sides for the reload button, so the site stays centred.
            .padding(.horizontal, isCompact ? 12 : PoyoluSpacing.touch)
            .opacity(mode == .page || mode == .tabs ? 1 : 0)

            // Reload, inside the bar on the right: a ring fills with the
            // page's progress around a stop mark while it loads.
            if let webTab = model.selectedWebTab {
                let on = mode == .page && !isCompact
                if on {
                    ShieldControl(ink: barInk) { showProtection = true }
                        .matchedTransitionSource(id: "shield", in: shieldTransition)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 2)
                }
                PillReloadButton(webTab: webTab, ink: barInk) { model.reloadOrStop() }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 4)
                    .opacity(on ? 1 : 0)
                    .scaleEffect(on ? 1 : 0.6, anchor: .trailing)
                    .allowsHitTesting(on)
                    .accessibilityHidden(!on)
            }

            // Searching: the field.
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .semibold))
                TextField("Search \(model.settings.searchEngine.displayName) or enter website", text: $query,
                          selection: $selection)
                    .font(.system(size: 16, weight: .medium))
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($fieldFocused)
                    .onSubmit { submit() }
                    .accessibilityLabel("Search or enter website")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Spot.secondary)
                            .frame(width: PoyoluSpacing.touch, height: PoyoluSpacing.touch)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Clear")
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .opacity(searching ? 1 : 0)
            .allowsHitTesting(searching)
        }
        .frame(width: rect.width, height: rect.height)
        .contentShape(Capsule())
        .spotGlass(Capsule(), tint: searching ? nil : barTint)
        .offset(x: pillDX)
        .gesture(pillTap, including: searching ? .subviews : .all)
        .simultaneousGesture(pillHold, including: searching ? .subviews : .all)
        .simultaneousGesture(pillDrag, including: searching ? .subviews : .all)
        .position(x: rect.midX, y: rect.midY)
        .opacity(visible ? 1 : 0)
        // Out of the way at once when the grid opens, so it never overlaps
        // the grid's own bar.
        .animation(.easeOut(duration: visible ? 0.3 : 0.1), value: visible)
        .allowsHitTesting(visible)
        .animation(simpleMotion ? nil : Spot.pillMotion, value: rect)
        .accessibilityElement(children: searching || mode == .page ? .contain : .ignore)
        .accessibilityLabel(mode == .home ? "Search or enter website" : "Address, \(address)")
        .accessibilityAddTraits(searching ? [] : .isButton)
    }

    private var address: String {
        guard let tab = model.selectedTab, let url = model.selectedWebTab?.url ?? tab.url else { return "" }
        if config.address == .title, let title = model.selectedWebTab?.title, !title.isEmpty { return title }
        return AddressResolver.displayHost(for: url)
    }

    private func quick(_ action: QuickAction) {
        switch action {
        case .disabled: break
        case .commands: model.startWithCommands = true; startSearch()
        case .tabs: showTabs()
        case .copy: model.copySelectedLink()
        case .reload: model.reloadOrStop()
        case .paste: model.browserTool = .paste
        case .newTab: model.newTab(mode: model.selectedMode)
        }
    }

    private var pillTap: AnyGesture<Void> {
        let action = config.doubleTap ?? .disabled
        if action == .disabled || mode != .page || compact {
            return AnyGesture(singlePillTap.map { _ in () })
        }
        let double = SpatialTapGesture(count: 2, coordinateSpace: .named("spot"))
            .onEnded { _ in quick(action) }
        return AnyGesture(double.exclusively(before: singlePillTap).map { _ in () })
    }

    private var singlePillTap: some Gesture {
        SpatialTapGesture(coordinateSpace: .named("spot")).onEnded { tap in
            if mode == .page, !isCompact, tap.location.x >= pillRect.minX,
               tap.location.x <= pillRect.minX + PoyoluSpacing.touch + 2 {
                showProtection = true
                return
            }
            // A tap on a bar button belongs to the button, even if the pill
            // (drawn above the buttons) was still sliding back over it.
            if mode == .page, !isCompact,
               let kind = Self.barKinds.first(where: { buttonRect($0)?.contains(tap.location) == true }) {
                perform(kind)
                return
            }
            switch mode {
            case .home: startSearch()
            case .page:
            if compact { model.selectedWebTab?.resetToolbar(); withAnimation(Spot.pillMotion) { compact = false } } else { startSearch() }
            default: break
            }
        }
    }

    private static let barKinds: [ToolbarItemKind] = [.back, .forward, .tabs, .share, .reload, .menu]

    private var pillHold: some Gesture {
        LongPressGesture(minimumDuration: 0.55).onEnded { _ in
            guard mode == .page, !compact else { return }
            runGesture(up: false)
        }
    }

    private var pillDrag: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($pillDragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                guard mode == .page, config.sideSwipeAction != .off else { return }
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height) || swipeDX != 0 else { return }
                if config.sideSwipeAction == .switchTabs {
                    // The page follows the finger; with nothing that way
                    // (before the first tab) it only gives a little.
                    let room = swipeTarget(dx < 0 ? 1 : -1) != nil || dx < 0
                    swipeDX = room ? dx : dx * 0.25
                    pillDX = max(-60, min(60, dx * 0.3))
                } else {
                    pillDX = max(-140, min(140, dx))
                }
            }
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                // Swipe down on the bar to put the ··· menu away.
                if model.isShowingPageMenu, dy > 30, dy > abs(dx) {
                    withAnimation(Spot.motion) { model.isShowingPageMenu = false }
                    withAnimation(Spot.pillMotion) { pillDX = 0 }
                    return
                }
                guard mode == .page else { return }
                if swipeDX != 0 {
                    finishSwipe(dx, predicted: value.predictedEndTranslation.width)
                    return
                }
                if abs(dx) > 60, abs(dx) > abs(dy) {
                    switch config.sideSwipeAction {
                    case .switchTabs: switchTab(dx < 0 ? 1 : -1); return
                    case .backForward: if dx > 0 { model.goBack() } else { model.goForward() }
                    case .off: break
                    }
                } else if dy > 40, dy > abs(dx), !compact {
                    quick(config.swipeDown ?? .disabled)
                } else if dy < -40 {
                    runGesture(up: true)
                }
                withAnimation(Spot.pillMotion) { pillDX = 0 }
            }
    }

    // MARK: Popovers

    @ViewBuilder private var historyPopover: some View {
        if histPop, let webView = model.selectedWebTab?.webView {
            let items = Array(webView.backForwardList.backList.reversed().prefix(10))
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001)
                    .onTapGesture { withAnimation(Spot.motion) { histPop = false } }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Back history")
                        .font(.system(size: 13))
                        .foregroundStyle(Spot.secondary)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 4)
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        Button {
                            histPop = false
                            webView.go(to: item)
                        } label: {
                            HStack(spacing: 12) {
                                SiteIcon(url: item.url, size: 18, privateTabID: isPrivate ? model.tabs.selectedID : nil)
                                Text(item.title?.isEmpty == false ? item.title! : AddressResolver.displayHost(for: item.url))
                                    .font(.system(size: 16))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
                .frame(width: 260)
                .spotDarkGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .frame(width: W - 32, height: max(0, onTop ? H - topRow - 70 : rowY - 8 - insets.top),
                       alignment: onTop ? .topLeading : .bottomLeading)
                .position(x: W / 2, y: onTop ? (H + topRow + 58) / 2 : (rowY - 8 + insets.top) / 2)
            }
            .frame(width: W, height: H)
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: onTop ? .topLeading : .bottomLeading)))
        }
    }

    /// Temporary replacement for the browser toolbar, never a glass layer
    /// over the address bar. Undo removes the most recent saved rule.
    private var hidingBarY: CGFloat { H - bottomGap - 48 }

    private var hidingBar: some View {
        HStack(spacing: 6) {
            Text("Tap an item to hide it")
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Button {
                model.restoreLastHiddenItem()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(model.hiddenItemCountForSelectedSite == 0)
            .opacity(model.hiddenItemCountForSelectedSite == 0 ? 0.35 : 1)
            .accessibilityLabel("Undo last hidden item")
            Button {
                model.setHidingItems(false)
            } label: {
                Text("Done")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Capsule().fill(Color.accentColor))
                    .foregroundStyle(.black)
            }
            .buttonStyle(SinkButtonStyle())
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(minHeight: 54)
        .spotDarkGlass(Capsule())
        .padding(.horizontal, 14)
        .frame(width: W)
        .position(x: W / 2, y: hidingBarY)
        .transition(reduceMotion ? .identity : .offset(y: onTop ? -12 : 12).combined(with: .opacity))
    }

    @ViewBuilder private var toastView: some View {
        if let toast = model.toast {
            Text(toast)
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 18)
                .frame(height: 38)
                .spotDarkGlass(Capsule())
                .position(x: W / 2, y: (onTop ? insets.top + 73 : insets.top + 17) + 19)
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
        }
    }
}

/// Where the bar's pieces sit, as in the mockup: round 48-point buttons
/// with 8 points between them, the address filling the rest; or, in two
/// rows, the address across the top and the buttons spread out below.
struct SpotBarLayout {
    let width: CGFloat
    let kinds: [ToolbarItemKind]
    let twoRows: Bool

    private var buttons: [ToolbarItemKind] { kinds.filter { $0 != .pill } }

    var pillWidth: CGFloat { twoRows ? width : width - CGFloat(buttons.count) * 56 }

    func contains(_ kind: ToolbarItemKind) -> Bool { kinds.contains(kind) }

    func x(_ kind: ToolbarItemKind) -> CGFloat {
        if twoRows {
            if kind == .pill { return 0 }
            guard let index = buttons.firstIndex(of: kind) else { return 0 }
            let n = buttons.count
            return n == 1 ? (width - 48) / 2 : CGFloat(index) * (width - 48) / CGFloat(n - 1)
        }
        var x: CGFloat = 0
        for item in kinds {
            if item == kind { return x }
            x += (item == .pill ? pillWidth : 48) + 8
        }
        return 0
    }
}

/// Grows a page out of a rectangle, or shrinks it into one.
private struct ZoomTo: ViewModifier {
    let scale: CGFloat
    let anchor: UnitPoint
    let hidden: Bool

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: hidden ? 22 / max(scale, 0.1) : 0, style: .continuous))
            .scaleEffect(scale, anchor: anchor)
            .opacity(hidden ? 0 : 1)
    }
}

/// Poyolu's mark: a ring with a small moon above it.
struct PoyoluLogo: View {
    var body: some View {
        GeometryReader { proxy in
            let k = proxy.size.width / 48
            ZStack(alignment: .topLeading) {
                Circle()
                    .stroke(.white, lineWidth: 4 * k)
                    .frame(width: 26 * k, height: 26 * k)
                    .position(x: 20 * k, y: 26 * k)
                Circle()
                    .fill(.white)
                    .frame(width: 12 * k, height: 12 * k)
                    .position(x: 33 * k, y: 14 * k)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The open tabs as tilted cards drifting right to left, as in the
/// mockup. Drag a card up to close it; tap it to open.
private struct SpotTabStrip: View {
    @Environment(\.poyoluLowPower) private var lowPower
    @Environment(\.scenePhase) private var scenePhase
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tabs: [TabRecord]
    /// False while the strip is hidden: its drift stops redrawing.
    var active = true
    let open: (UUID, CGRect) -> Void
    @State private var dragging: UUID?
    @State private var dragY: CGFloat = 0
    @State private var started = Date()

    private static let tilts: [Double] = [-7, 5, -3, 8, -5, 3, -8, 6]
    private static let lifts: [CGFloat] = [4, -6, 8, -2, 6, -8, 2, -4]

    var body: some View {
        let loop = tabs.count >= 3
        let setWidth = CGFloat(tabs.count) * 114
        let duration = Double(tabs.count) * 7
        let paused = !active || !loop || dragging != nil || reduceMotion || lowPower || scenePhase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { context in
            let elapsed = context.date.timeIntervalSince(started)
            let shift = loop && !reduceMotion && !lowPower
                ? CGFloat((elapsed / duration).truncatingRemainder(dividingBy: 1)) * setWidth : 0
            HStack(spacing: 14) {
                ForEach(0..<(loop ? 2 : 1), id: \.self) { copy in
                    ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                        card(tab, index: index + copy * tabs.count)
                    }
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 24)
            .offset(x: -shift)
            .frame(maxWidth: .infinity, alignment: loop ? .leading : .center)
        }
        .clipped()
    }

    private func card(_ tab: TabRecord, index: Int) -> some View {
        let isDragging = dragging == tab.id
        let dy = isDragging ? min(0, dragY) : 0
        return GeometryReader { proxy in
            ZStack(alignment: .bottomLeading) {
                PagePicture(url: tab.url, snapshot: model.webTab(for: tab.id)?.snapshot, profileID: tab.profileID, isPrivate: tab.isPrivate)
                LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.72), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                Text(AddressResolver.displayHost(for: tab.url))
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                    .padding(.leading, 10)
                    .padding(.trailing, 8)
                    .padding(.bottom, 9)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(TabFocusRing(visible: tab.id == model.tabs.selectedID, radius: 24))
            .shadow(color: .black.opacity(0.4), radius: 15, y: 14)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .onTapGesture { open(tab.id, proxy.frame(in: .named("spot"))) }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        dragging = tab.id
                        dragY = value.translation.height
                    }
                    .onEnded { value in
                        if value.translation.height < -70 {
                            withAnimation(.easeOut(duration: 0.26)) { dragY = -420 }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
                                model.close(tab.id)
                                dragging = nil
                                dragY = 0
                            }
                        } else {
                            withAnimation(Spot.motion) { dragging = nil; dragY = 0 }
                        }
                    })
        }
        .frame(width: 100, height: 124)
        .scaleEffect(isDragging ? 0.96 : 1)
        .rotationEffect(.degrees(isDragging ? 0 : Self.tilts[index % 8]))
        .offset(y: dy + Self.lifts[index % 8])
        .opacity(max(0.25, 1 + Double(dy) / 260))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.displayTitle)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(tab.id, .zero) }
    }
}

/// Reports the selected page's scroll direction.
private struct SpotScrollWatcher: View {
    let webTab: WebTab
    let onChange: (Bool) -> Void

    var body: some View {
        Color.clear
            .onChange(of: webTab.isScrollingDown) { _, down in onChange(down) }
    }
}

/// Where each tab card sits in the grid, kept outside SwiftUI's state so a
/// scrolling grid doesn't redraw the whole screen on every frame.
@MainActor
final class CardFrames {
    private var frames: [UUID: CGRect] = [:]

    subscript(id: UUID) -> CGRect? {
        get { frames[id] }
        set { frames[id] = newValue }
    }
}

/// The address bar's reload button. While the page loads it becomes a stop
/// mark inside a ring that fills with the load's progress; when the page
/// finishes, the arrow comes back with a turn. Reads the page's progress
/// itself, so only this button redraws as it ticks.
private struct PillReloadButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
    let webTab: WebTab
    let ink: Color
    let action: () -> Void
    @State private var finished = 0

    var body: some View {
        let loading = webTab.isLoading
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(ink.opacity(0.18), lineWidth: 2)
                    .opacity(loading ? 1 : 0)
                Circle()
                    .trim(from: 0, to: loading ? max(0.05, webTab.progress) : 1)
                    .stroke(ink.opacity(0.9), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(loading ? 1 : 0)
                    .animation(reduced || saving ? nil : PoyoluMotion.rearrange, value: webTab.progress)
                Image(systemName: loading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: loading ? 9 : 14, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.rotate, value: reduced || saving ? 0 : finished)
            }
            .frame(width: 22, height: 22)
            .frame(width: PoyoluSpacing.touch, height: PoyoluSpacing.touch)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .animation(reduced || saving ? nil : PoyoluMotion.rearrange, value: loading)
        .onChange(of: loading) { _, now in if !now { finished += 1 } }
        .accessibilityLabel(loading ? "Stop loading" : "Reload")
    }
}

private struct CardCover {
    let id: UUID
    let token: UUID
    let image: UIImage?
    let host: String
}

/// Keep one immutable card visible over the selected live host until WebKit
/// has submitted an update for this document. Never poll or capture a full screen.
private struct CardHandoff: View {
    let tab: WebTab
    let cover: CardCover
    let visible: Bool
    let reveal: () -> Void
    @State private var stalled = false

    var body: some View {
        ZStack {
            Color(uiColor: tab.pageSurface)
            if let image = cover.image {
                GeometryReader { proxy in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                        .clipped()
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "globe").font(.largeTitle)
                    Text(cover.host).font(.headline).lineLimit(1)
                }
                .foregroundStyle(tab.pageSurface.prefersDarkInk ? Color.black : Color.white)
                .padding(.horizontal, 24)
            }
            if stalled {
                Button("Show live page", action: reveal).buttonStyle(.borderedProminent)
                    .offset(y: 100)
            }
        }
        .task(id: visible) {
            guard visible else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            stalled = true
        }
        .task(id: [visible, tab.isLoading, tab.committedFrame]) {
            guard visible else { return }
            let view = tab.webView
            guard tab.committedFrame || (!view.isLoading && view.url != nil) else { return }
            let revision = tab.readerNavigationRevision
            await Task.yield()
            guard !Task.isCancelled, view.window != nil else { return }
            let config = WKSnapshotConfiguration()
            config.afterScreenUpdates = true
            config.snapshotWidth = 24
            let image = try? await view.takeSnapshot(configuration: config)
            guard !Task.isCancelled, revision == tab.readerNavigationRevision,
                  image != nil || !view.isLoading else { return }
            reveal()
        }
    }
}

/// Only chrome observes continuous scroll. Layout and WebKit insets change at the detents.
private struct ScrollChrome: ViewModifier {
    let tab: WebTab?
    let top: Bool
    let compact: Bool
    let reduced: Bool
    let buttons: Bool
    func body(content: Content) -> some View {
        let progress = reduced ? 0 : (tab?.toolbarProgress ?? 0)
        let travel = compact ? progress - 1 : progress
        content.offset(y: (top ? -1 : 1) * travel * 14)
            .opacity(buttons ? 1 - Double(progress) * 0.85 : 1)
    }
}
