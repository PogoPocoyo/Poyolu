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

/// The tab overview: a two-column grid of page cards for one space (or
/// Private), over the page's drifting colours washed in the space's hue.
/// Space chips along the bottom switch groups; the grid slides across.
/// Opened from the tabs button, by swiping the island up, or by pinching in
/// on a page.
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
    @AppStorage(PoyoluBackdrop.storageKey) private var backdrop = PoyoluBackdrop.standard.rawValue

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
            PageBackdrop(webTab: model.selectedWebTab, fallback: model.anyPageSnapshot())
                .overlay {
                    // On the dusk scene only a breath of the space's hue, so
                    // the scene still reads through the glass cards.
                    let scene = backdrop == PoyoluBackdrop.scene.rawValue
                    LinearGradient(colors: [hueColor.opacity(scene ? 0.22 : 0.62), hueColor.opacity(scene ? 0.06 : 0.25),
                                            Color.black.opacity(scene ? 0.3 : 0.5)],
                                   startPoint: .top, endPoint: .bottom)
                        .animation(.easeInOut(duration: 0.5), value: shown)
                }
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header(count: tabs.count)
                ZStack {
                    Group {
                        if isLocked && !tabs.isEmpty {
                            VStack {
                                Spacer()
                                PrivateLockView()
                                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                                    .padding(18)
                                Spacer()
                            }
                        } else if tabs.isEmpty {
                            VStack {
                                Spacer()
                                emptyState
                                Spacer()
                            }
                        } else {
                            grid(tabs)
                        }
                    }
                    .id(shown)
                    .transition(.asymmetric(
                        insertion: .move(edge: slideForward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: slideForward ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxHeight: .infinity)
                .clipped()
            }
            .foregroundStyle(Theme.ink)

            footer
        }
        // Dark glass over a dark backdrop in either appearance.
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

    // MARK: Header

    private func header(count: Int) -> some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(shownSpace?.name ?? "Private")
                    .displayFont(38)
                    .tracking(-0.6)
                    .contentTransition(.interpolate)
                Text(count == 1 ? "1 tab" : "\(count) tabs")
                    .scaledFont(15, relativeTo: .subheadline)
                    .foregroundStyle(Theme.inkSecondary)
                    .contentTransition(.numericText())
            }
            .animation(.poyoluMorph, value: shown)
            .animation(.poyoluMorph, value: count)
            Spacer()
            if shown == .privateTabs && count > 1 && !model.isPrivateLocked {
                Button {
                    withAnimation(.poyoluLand) { model.closeAllPrivateTabs() }
                } label: {
                    Text("Close All")
                        .scaledFont(15, weight: .medium, relativeTo: .subheadline)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .glassSurface(Capsule(), tint: Color.red.opacity(0.35))
                }
                .buttonStyle(SinkButtonStyle())
                .transition(.condense)
            }
            glassIconButton("laptopcomputer.and.iphone", "Synced Tabs", size: 42) { model.isShowingSyncedTabs = true }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    // MARK: Grid

    private func grid(_ tabs: [TabRecord]) -> some View {
        let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                    GridTabCard(tab: tab, webTab: model.webTab(for: tab.id),
                                isSelected: tab.id == model.tabs.selectedID,
                                ring: hueColor,
                                select: { model.select(tab.id) },
                                close: { withAnimation(.poyoluLand) { model.close(tab.id) } })
                        .cascade(index, visible: appeared)
                        .transition(.condense)
                        .contextMenu { cardMenu(tab) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 120)
            .animation(.poyoluLand, value: tabs.map(\.id))
        }
        .scrollIndicators(.hidden)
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
                .scaledFont(30, weight: .light, relativeTo: .title)
            Text(shown == .privateTabs ? "No private tabs" : "No tabs in \(shownSpace?.name ?? "this space")")
                .scaledFont(22, weight: .light, relativeTo: .title3)
            Text(shown == .privateTabs
                 ? "Private tabs keep their cookies and storage in memory and are never restored or backed up."
                 : "Tap + to open one.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: 340)
        .glassSurface(RoundedRectangle(cornerRadius: 30, style: .continuous), interactive: false, dark: true)
    }

    // MARK: Footer

    private var footer: some View {
        GlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: newTab) {
                    Image(systemName: "plus")
                        .scaledFont(18, weight: .semibold, relativeTo: .title3)
                        .glassCircle(48)
                }
                .buttonStyle(SinkButtonStyle())
                .accessibilityLabel(shown == .privateTabs ? "New Private Tab" : "New Tab")

                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(model.spaces.spaces) { space in
                                chip(.space(space.id), title: space.name, color: space.color)
                                    .id(TabSection.space(space.id))
                                    .contextMenu { spaceMenu(space) }
                            }
                            chip(.privateTabs, title: "Private", color: Theme.privateTint, symbol: "eyeglasses")
                                .id(TabSection.privateTabs)
                        }
                        .padding(4)
                    }
                    .scrollIndicators(.hidden)
                    .frame(height: 48)
                    .glassSurface(Capsule(), interactive: false)
                    .onChange(of: shown) { _, section in
                        withAnimation(.poyoluMorph) { proxy.scrollTo(section, anchor: .center) }
                    }
                }

                Button(action: dismiss) {
                    Text("Done")
                        .scaledFont(15, weight: .semibold, relativeTo: .subheadline)
                        .padding(.horizontal, 18)
                        .frame(height: 48)
                        .foregroundStyle(Theme.sandInk)
                        .background(Capsule().fill(Theme.sand))
                }
                .buttonStyle(SinkButtonStyle())
            }
            .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func chip(_ section: TabSection, title: String, color: Color, symbol: String? = nil) -> some View {
        let selected = section == shown
        return Button {
            show(section)
        } label: {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).scaledFont(12, weight: .semibold, relativeTo: .caption)
                } else {
                    Circle().fill(color).frame(width: 8, height: 8)
                }
                Text(title)
                    .scaledFont(14, weight: .medium, relativeTo: .subheadline)
                    .lineLimit(1)
            }
            .padding(.horizontal, 13)
            .frame(height: 40)
            .contentShape(Capsule())
            .foregroundStyle(selected ? Theme.sandInk : Theme.ink)
            .background {
                if selected {
                    Capsule()
                        .fill(Theme.sand)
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

/// One tab in the grid: the page's picture under its title. Tap to open it;
/// fling it sideways to close it.
private struct GridTabCard: View {
    let tab: TabRecord
    let webTab: WebTab?
    let isSelected: Bool
    let ring: Color
    let select: () -> Void
    let close: () -> Void
    @State private var dragX: CGFloat = 0

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                SiteMonogram(title: tab.displayTitle, url: tab.url, size: 20)
                Text(tab.url == nil ? "Start Page" : tab.displayTitle)
                    .scaledFont(13, weight: .medium, relativeTo: .footnote)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .scaledFont(10, weight: .bold, relativeTo: .caption2)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.white.opacity(0.18)))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SinkButtonStyle())
                .accessibilityLabel("Close \(tab.displayTitle)")
            }
            .padding(.leading, 10)
            .padding(.trailing, -3)
            .frame(height: 38)
            CardPreview(webTab: webTab, tab: tab)
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 20, bottomTrailingRadius: 20, style: .continuous))
                .padding([.horizontal, .bottom], 4)
        }
        .foregroundStyle(Theme.ink)
        .glassSurface(shape, dark: true)
        .overlay {
            if isSelected {
                shape.stroke(ring, lineWidth: 3)
                    .shadow(color: ring.opacity(0.8), radius: 8)
                    .padding(-3)
            }
        }
        .contentShape(shape)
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
                        withAnimation(.easeIn(duration: 0.18)) {
                            dragX = fling < 0 ? -520 : 520
                        } completion: {
                            close()
                        }
                    } else {
                        withAnimation(.poyoluLand) { dragX = 0 }
                    }
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tab.displayTitle), \(AddressResolver.displayHost(for: tab.url))")
        .accessibilityAddTraits(isSelected ? AccessibilityTraits([.isButton, .isSelected]) : AccessibilityTraits.isButton)
        .accessibilityAction { select() }
    }
}

/// The page's picture, or its mark on drifting colours before one exists.
private struct CardPreview: View {
    let webTab: WebTab?
    let tab: TabRecord

    var body: some View {
        if let webTab {
            Live(webTab: webTab, tab: tab)
        } else {
            Placeholder(tab: tab)
        }
    }

    private struct Live: View {
        let webTab: WebTab
        let tab: TabRecord

        var body: some View {
            if let snapshot = webTab.snapshot {
                Color.clear
                    .overlay(alignment: .top) {
                        Image(uiImage: snapshot)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                    .transition(.condense)
            } else {
                Placeholder(tab: tab)
            }
        }
    }

    private struct Placeholder: View {
        let tab: TabRecord

        var body: some View {
            ZStack {
                LinearGradient(colors: [SiteMonogram.color(for: tab.url).opacity(0.55), Color.black.opacity(0.35)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(SiteMonogram.letter(title: tab.displayTitle, url: tab.url))
                    .font(.system(size: 64, weight: .ultraLight))
                    .foregroundStyle(Theme.ink.opacity(0.85))
            }
        }
    }
}

/// The drifting colours of a page (or of a recent page, or Poyolu's own
/// palette).
struct PageBackdrop: View {
    var webTab: WebTab?
    var fallback: UIImage? = nil
    @AppStorage(PoyoluBackdrop.storageKey) private var backdrop = PoyoluBackdrop.standard.rawValue

    var body: some View {
        if backdrop == PoyoluBackdrop.scene.rawValue {
            DuskScene()
        } else if let webTab {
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
