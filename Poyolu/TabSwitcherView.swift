import PoyoluCore
import SwiftUI
import UIKit

extension SpaceStore.Space {
    var color: Color { Color(hue: hue / 360, saturation: 0.55, brightness: 0.78) }
}

/// Which group of tabs the overview shows.
enum TabSection: Hashable {
    case space(UUID)
    case privateTabs
}

/// The tab overview, laid out like a profile page for each Space: a cover
/// photo from its pages fading into frosted dark, the Space's name in big
/// bold type, a white New Tab button, three counts, and a two-column grid of
/// its tabs. Spaces sit in a glass bar along the bottom; the page slides
/// across when you switch. Opened from the tabs button, by swiping the
/// toolbar up, or by pinching in on a page.
struct TabSwitcherView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: TabSection
    @State private var appeared = false
    @State private var slideForward = true
    @State private var renaming: SpaceStore.Space?
    @State private var nameText = ""
    @State private var isAddingSpace = false
    @Namespace private var chipPill

    init(initial: TabSection) {
        _shown = State(initialValue: initial)
    }

    private var sections: [TabSection] {
        model.spaces.spaces.map { TabSection.space($0.id) } + [.privateTabs]
    }

    private var shownSpace: SpaceStore.Space? {
        if case .space(let id) = shown { return model.spaces.space(id) }
        return nil
    }

    private var hueColor: Color { shownSpace?.color ?? Theme.privateTint }

    private var shownTabs: [TabRecord] {
        switch shown {
        case .space(let id): model.tabsInSpace(id)
        case .privateTabs: model.tabs.tabs(in: .private)
        }
    }

    private var isLocked: Bool { shown == .privateTabs && model.isPrivateLocked }

    var body: some View {
        let tabs = shownTabs
        ZStack(alignment: .bottom) {
            Theme.canvas.ignoresSafeArea()

            page(tabs)
                .id(shown)
                .transition(.asymmetric(
                    insertion: .move(edge: slideForward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: slideForward ? .leading : .trailing).combined(with: .opacity)))

            footer
        }
        .overlay(alignment: .top) { topButtons }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear { appeared = true }
        .sensoryFeedback(.selection, trigger: shown)
        .alert("Rename Space", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $nameText)
            Button("Save") {
                if let space = renaming { model.spaces.rename(space.id, to: nameText) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("New Space", isPresented: $isAddingSpace) {
            TextField("Name", text: $nameText)
            Button("Create") {
                let space = model.spaces.addSpace(named: nameText.trimmingCharacters(in: .whitespacesAndNewlines))
                show(.space(space.id))
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func show(_ section: TabSection) {
        guard section != shown else { return }
        let from = sections.firstIndex(of: shown) ?? 0
        let to = sections.firstIndex(of: section) ?? 0
        slideForward = to > from
        appeared = false
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .poyoluMorph) { shown = section }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            appeared = true
        }
    }

    private func dismiss() {
        model.isShowingTabSwitcher = false
    }

    private func newTab() {
        switch shown {
        case .space(let id): model.newTab(inSpace: id)
        case .privateTabs: model.newTab(mode: .private)
        }
    }

    // MARK: Top

    private var topButtons: some View {
        HStack {
            glassIconButton("chevron.down", "Back to Page", size: 44, action: dismiss)
            Spacer()
            Menu {
                if let space = shownSpace {
                    spaceMenu(space)
                } else {
                    Button(role: .destructive) {
                        withAnimation(.poyoluLand) { model.closeAllPrivateTabs() }
                    } label: {
                        Label("Close All Private Tabs", systemImage: "xmark")
                    }
                    .disabled(model.tabs.tabs(in: .private).isEmpty || model.isPrivateLocked)
                }
                Divider()
                Button { model.isShowingSyncedTabs = true } label: {
                    Label("Tabs on Other Devices", systemImage: "laptopcomputer.and.iphone")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .scaledFont(17, weight: .semibold, relativeTo: .body)
                    .glassCircle(44)
            }
            .accessibilityLabel("Space Options")
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: Page

    private func page(_ tabs: [TabRecord]) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                cover(tabs)
                profile(tabs)
                    .padding(.horizontal, 20)
                    .padding(.top, -96)
                Group {
                    if isLocked && !tabs.isEmpty {
                        PrivateLockView()
                            .frame(height: 320)
                            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                            .padding(.horizontal, 12)
                    } else if tabs.isEmpty {
                        emptyState
                            .padding(.horizontal, 20)
                    } else {
                        grid(tabs)
                    }
                }
                .padding(.top, 22)
            }
            .padding(.bottom, 120)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
    }

    /// The page to take the cover photo from: the selected tab if it's here,
    /// else the newest page that has a picture.
    private func coverTab(_ tabs: [TabRecord]) -> TabRecord? {
        let withPages = tabs.filter { $0.url != nil }
        if let selected = withPages.first(where: { $0.id == model.tabs.selectedID }) { return selected }
        return withPages.last { LeadImages.shared.hasImage(for: $0.url) } ?? withPages.last
    }

    /// A photo from the Space's pages over the top of the screen, fading
    /// through a frosted band into the dark below.
    private func cover(_ tabs: [TabRecord]) -> some View {
        let tab = isLocked ? nil : coverTab(tabs)
        return ZStack {
            if let tab {
                PagePicture(url: tab.url, title: tab.displayTitle,
                            snapshot: model.webTab(for: tab.id)?.snapshot, letterSize: 180)
                    .overlay {
                        PagePicture(url: tab.url, title: tab.displayTitle,
                                    snapshot: model.webTab(for: tab.id)?.snapshot, letterSize: 180)
                            .blur(radius: 28)
                            .mask {
                                LinearGradient(stops: [.init(color: .clear, location: 0.4),
                                                       .init(color: .black, location: 0.8)],
                                               startPoint: .top, endPoint: .bottom)
                            }
                    }
            } else {
                LinearGradient(colors: [hueColor, hueColor.opacity(0.45)], startPoint: .top, endPoint: .bottom)
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.3), location: 0),
                                   .init(color: .clear, location: 0.22),
                                   .init(color: Theme.canvas.opacity(0.55), location: 0.62),
                                   .init(color: Theme.canvas, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(height: 440)
        .clipped()
        .visualEffect { content, proxy in
            // Drifts slower than the page as it scrolls, and stretches when
            // pulled down.
            let y = proxy.frame(in: .scrollView).minY
            return content
                .offset(y: y < 0 ? -y * 0.4 : -y)
                .scaleEffect(y > 0 ? 1 + y / 440 : 1, anchor: .top)
        }
        .animation(.poyoluFade, value: tab?.id)
        .accessibilityHidden(true)
    }

    private func profile(_ tabs: [TabRecord]) -> some View {
        VStack(spacing: 18) {
            Text(shownSpace?.name ?? "Private")
                .scaledFont(46, weight: .heavy, relativeTo: .largeTitle)
                .tracking(-1.4)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                .cascade(0, visible: appeared)

            HStack(spacing: 10) {
                Button(action: newTab) {
                    Label(shown == .privateTabs ? "New Private Tab" : "New Tab", systemImage: "plus")
                        .scaledFont(16, weight: .bold, relativeTo: .callout)
                        .foregroundStyle(Theme.canvas)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Capsule().fill(.white))
                        .contentShape(Capsule())
                }
                .buttonStyle(SinkButtonStyle())
                if shown == .privateTabs {
                    glassIconButton("xmark", "Close All Private Tabs", size: 52) {
                        withAnimation(.poyoluLand) { model.closeAllPrivateTabs() }
                    }
                    .disabled(tabs.isEmpty || model.isPrivateLocked)
                    .opacity(tabs.isEmpty || model.isPrivateLocked ? 0.4 : 1)
                } else {
                    glassIconButton("eyeglasses", "Private Tabs", size: 52) { show(.privateTabs) }
                }
            }
            .cascade(1, visible: appeared)

            stats(tabs)
                .cascade(2, visible: appeared)

            if shown != .privateTabs {
                syncedCard
                    .cascade(3, visible: appeared)
            }
        }
    }

    private func stats(_ tabs: [TabRecord]) -> some View {
        let blocked = tabs.reduce(0) { $0 + (model.webTab(for: $1.id)?.blockedCount ?? 0) }
        return HStack(spacing: 0) {
            stat(tabs.count, tabs.count == 1 ? "Open tab" : "Open tabs")
            stat(blocked, blocked == 1 ? "Tracker blocked" : "Trackers blocked")
            stat(model.essentials.pins.count, "Essentials")
        }
        .animation(.poyoluMorph, value: tabs.count)
        .animation(.poyoluMorph, value: blocked)
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value, format: .number)
                .scaledFont(30, weight: .heavy, monospacedDigits: true, relativeTo: .title)
                .contentTransition(.numericText(value: Double(value)))
            Text(label)
                .scaledFont(13, relativeTo: .footnote)
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var syncedCard: some View {
        Button { model.isShowingSyncedTabs = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .scaledFont(18, weight: .medium, relativeTo: .body)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tabs on your other devices")
                        .scaledFont(15, weight: .semibold, relativeTo: .subheadline)
                    Text("Open what you left in Zen, here.")
                        .scaledFont(13, relativeTo: .footnote)
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .scaledFont(13, weight: .bold, relativeTo: .footnote)
                    .foregroundStyle(.white.opacity(0.5))
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
            .glassSurface(RoundedRectangle(cornerRadius: 22, style: .continuous), dark: true)
        }
        .buttonStyle(CardPressStyle())
    }

    // MARK: Grid

    private func grid(_ tabs: [TabRecord]) -> some View {
        let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 20) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                GridTabCard(tab: tab, webTab: model.webTab(for: tab.id),
                            isSelected: tab.id == model.tabs.selectedID,
                            select: { model.select(tab.id) },
                            close: { withAnimation(.poyoluLand) { model.close(tab.id) } })
                    .cascade(index + 4, visible: appeared)
                    .transition(.condense)
                    .contextMenu { cardMenu(tab) }
            }
        }
        .padding(.horizontal, 12)
        .animation(.poyoluLand, value: tabs.map(\.id))
    }

    @ViewBuilder private func cardMenu(_ tab: TabRecord) -> some View {
        if tab.mode == .normal && model.spaces.spaces.count > 1 {
            Menu {
                ForEach(model.spaces.spaces) { space in
                    if space.id != model.spaces.spaceID(for: tab.id) {
                        Button(space.name) {
                            withAnimation(.poyoluLand) { model.moveTab(tab.id, toSpace: space.id) }
                        }
                    }
                }
            } label: {
                Label("Move to Space", systemImage: "rectangle.stack")
            }
        }
        if let url = tab.url {
            ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
        }
        Button(role: .destructive) {
            withAnimation(.poyoluLand) { model.close(tab.id) }
        } label: {
            Label("Close Tab", systemImage: "xmark")
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: shown == .privateTabs ? "eyeglasses" : "square.on.square")
                .scaledFont(28, weight: .regular, relativeTo: .title)
            Text(shown == .privateTabs ? "No private tabs" : "No tabs in \(shownSpace?.name ?? "this Space")")
                .scaledFont(20, weight: .bold, relativeTo: .title3)
            Text(shown == .privateTabs
                 ? "Private tabs keep their cookies and storage in memory and are never restored or backed up."
                 : "Tap New Tab to open one.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassSurface(RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false, dark: true)
        .cascade(4, visible: appeared)
    }

    // MARK: Footer

    /// The Spaces as a glass segmented bar, and a round button for a new
    /// Space. The white selection slides between them.
    private var footer: some View {
        GlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 2) {
                            ForEach(model.spaces.spaces) { space in
                                chip(.space(space.id), title: space.name)
                                    .id(TabSection.space(space.id))
                                    .contextMenu { spaceMenu(space) }
                            }
                            chip(.privateTabs, title: "Private", symbol: "eyeglasses")
                                .id(TabSection.privateTabs)
                        }
                        .padding(5)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 54)
                    .glassSurface(Capsule(), interactive: false, dark: true)
                    .onChange(of: shown) { _, section in
                        withAnimation(.poyoluMorph) { proxy.scrollTo(section, anchor: .center) }
                    }
                }

                Button {
                    nameText = ""
                    isAddingSpace = true
                } label: {
                    Image(systemName: "plus")
                        .scaledFont(18, weight: .semibold, relativeTo: .title3)
                        .glassCircle(54)
                }
                .buttonStyle(SinkButtonStyle())
                .accessibilityLabel("New Space")
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, Theme.canvas.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                .frame(height: 140)
                .padding(.bottom, -60)
                .allowsHitTesting(false)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func chip(_ section: TabSection, title: String, symbol: String? = nil) -> some View {
        let selected = section == shown
        return Button {
            show(section)
        } label: {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).scaledFont(13, weight: .semibold, relativeTo: .caption)
                }
                Text(title)
                    .scaledFont(15, weight: selected ? .bold : .semibold, relativeTo: .subheadline)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .contentShape(Capsule())
            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.7))
            .background {
                if selected {
                    Capsule()
                        .fill(Color.white.opacity(0.22))
                        .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 0.6))
                        .matchedGeometryEffect(id: "chip", in: chipPill)
                }
            }
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func spaceMenu(_ space: SpaceStore.Space) -> some View {
        Button {
            nameText = space.name
            renaming = space
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        Button {
            nameText = ""
            isAddingSpace = true
        } label: {
            Label("New Space", systemImage: "plus")
        }
        if model.spaces.spaces.count > 1 {
            Button(role: .destructive) {
                if shown == .space(space.id) {
                    show(.space(model.spaces.spaces.first { $0.id != space.id }?.id ?? space.id))
                }
                withAnimation(.poyoluMorph) { model.removeSpace(space.id) }
            } label: {
                Label("Delete Space (Tabs Move)", systemImage: "trash")
            }
        }
    }
}

/// One tab in the grid: the page's picture with a round glass close button,
/// and its title underneath. Tap to open it; fling it sideways to close it.
private struct GridTabCard: View {
    let tab: TabRecord
    let webTab: WebTab?
    let isSelected: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var dragX: CGFloat = 0

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 26, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CardPicture(tab: tab, webTab: webTab)
                .frame(height: 200)
                .clipShape(shape)
                .overlay {
                    if isSelected {
                        shape.stroke(Color.white, lineWidth: 3)
                            .padding(-1.5)
                            .transition(.opacity)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .scaledFont(11, weight: .bold, relativeTo: .caption2)
                            .foregroundStyle(.white)
                            .glassCircle(30)
                            .padding(7)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SinkButtonStyle())
                    .accessibilityLabel("Close \(tab.displayTitle)")
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(tab.url == nil ? "Start Page" : tab.displayTitle)
                    .scaledFont(14, weight: .semibold, relativeTo: .subheadline)
                    .lineLimit(1)
                Text(tab.url == nil ? "Poyolu" : AddressResolver.displayHost(for: tab.url))
                    .scaledFont(12, relativeTo: .caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .offset(x: dragX)
        .rotationEffect(.degrees(Double(dragX / 18)), anchor: .bottom)
        .opacity(1 - Double(min(abs(dragX) / 320, 0.7)))
        .simultaneousGesture(
            DragGesture(minimumDistance: 22)
                .onChanged { value in
                    if abs(value.translation.width) > abs(value.translation.height) * 1.3 {
                        dragX = value.translation.width
                    }
                }
                .onEnded { value in
                    let fling = value.predictedEndTranslation.width
                    if abs(dragX) > 20, abs(fling) > 150 {
                        withAnimation(.poyoluFling) {
                            dragX = fling < 0 ? -520 : 520
                        } completion: {
                            close()
                        }
                    } else {
                        withAnimation(.poyoluLand) { dragX = 0 }
                    }
                }
        )
        .animation(.poyoluMorph, value: isSelected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tab.displayTitle), \(AddressResolver.displayHost(for: tab.url))")
        .accessibilityAddTraits(isSelected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
        .accessibilityAction { select() }
    }
}

/// A tab's picture: the page's own photo, else its live snapshot, else its
/// colour. The start page shows Poyolu's dark canvas.
private struct CardPicture: View {
    let tab: TabRecord
    let webTab: WebTab?

    var body: some View {
        if tab.url == nil {
            ZStack {
                Theme.canvas
                Image(systemName: "sparkles")
                    .font(.system(size: 34, weight: .regular))
                    .foregroundStyle(.white.opacity(0.5))
            }
        } else if let webTab {
            Live(webTab: webTab, tab: tab)
        } else {
            PagePicture(url: tab.url, title: tab.displayTitle, letterSize: 80)
        }
    }

    private struct Live: View {
        let webTab: WebTab
        let tab: TabRecord

        var body: some View {
            PagePicture(url: tab.url, title: tab.displayTitle, snapshot: webTab.snapshot, letterSize: 80)
        }
    }
}

/// The drifting colours of a page (or of a recent page, or Poyolu's own
/// palette).
struct PageBackdrop: View {
    var webTab: WebTab?
    var fallback: UIImage? = nil

    var body: some View {
        if let webTab {
            Live(webTab: webTab, fallback: fallback)
        } else {
            DriftBackground(image: fallback)
        }
    }

    private struct Live: View {
        let webTab: WebTab
        let fallback: UIImage?

        var body: some View {
            DriftBackground(image: webTab.snapshot ?? fallback)
        }
    }
}
