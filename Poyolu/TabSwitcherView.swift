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

/// The tab overview, as in Safari: a grid of the tab group's pages, with
/// a bar along the bottom holding New Tab, the tab group menu (Private,
/// your groups, New Empty Tab Group) and Done. Pull down at the top to show
/// the Settings gear. Opened from the tabs button, by swiping the bar up, or
/// by pinching in on a page.
struct TabSwitcherView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: TabSection
    @State private var appeared = false
    @State private var slideForward = true
    @State private var renaming: SpaceStore.Space?
    @State private var nameText = ""
    @State private var removing: UUID?
    @State private var isAddingSpace = false
    /// How far the screen has been dragged back from the left edge.
    @State private var backDrag: CGFloat = 0
    @State private var screenWidth: CGFloat = 390
    /// The Settings gear, shown after scrolling up at the top.
    @State private var gearShown = false
    @AppStorage(StartLayout.columnsKey) private var columnSetting = StartLayout.defaultColumns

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
        .overlay(alignment: .topTrailing) { gear }
        .overlay(alignment: .leading) { backEdge }
        .offset(x: backDrag)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenWidth = max($0, 1) }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear { appeared = true }
        .confirmationDialog("Delete Space and move its contents?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { id in
            ForEach(model.spaces.spaces.filter { $0.id != id }) { target in
                Button("Move to " + target.name + " and Delete", role: .destructive) {
                    model.removeSpace(id, relocatingTo: target.id)
                    show(.space(target.id))
                }
            }
        }
        .alert("Rename Tab Group", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $nameText)
            Button("Save") {
                if let space = renaming { model.spaces.rename(space.id, to: nameText) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("New Tab Group", isPresented: $isAddingSpace) {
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
        withAnimation(.poyoluRecede) { model.isShowingTabSwitcher = false }
    }

    /// Swipe in from the left edge to go back to the page, as with any
    /// screen you've gone to.
    private var backEdge: some View {
        Color.clear
            .frame(width: 24)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .onChanged { value in backDrag = max(0, value.translation.width) }
                    .onEnded { value in
                        let travel = max(value.translation.width, value.predictedEndTranslation.width)
                        if travel > screenWidth * 0.4 {
                            withAnimation(.poyoluRecede) {
                                backDrag = 0
                                model.isShowingTabSwitcher = false
                            }
                        } else {
                            withAnimation(.poyoluLand) { backDrag = 0 }
                        }
                    }
            )
            .accessibilityHidden(true)
    }

    /// A new tab opens on the start page.
    private func newTab() {
        switch shown {
        case .space(let id):
            model.spaces.setCurrent(id)
            model.newTab(mode: .normal, focus: false)
        case .privateTabs:
            model.newTab(mode: .private, focus: false)
        }
    }

    // MARK: Top

    private var gear: some View {
        glassIconButton("gearshape", "Settings", size: 44) {
            withAnimation(.poyoluRecede) { model.isShowingSettings = true }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .opacity(gearShown ? 1 : 0)
        .offset(y: gearShown ? 0 : -14)
        .allowsHitTesting(gearShown)
        .accessibilityHidden(!gearShown)
    }

    // MARK: Page

    private func page(_ tabs: [TabRecord]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(shownSpace?.name ?? "Private")
                        .scaledFont(34, weight: .bold, relativeTo: .largeTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(tabs.count == 1 ? "1 tab" : "\(tabs.count) tabs")
                        .scaledFont(15, relativeTo: .subheadline)
                        .foregroundStyle(.white.opacity(0.6))
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 20)
                .padding(.top, 58)
                .padding(.bottom, 18)
                .cascade(0, visible: appeared)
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
            }
            .padding(.bottom, 120)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.always)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { old, new in
            // Scrolling up at the top brings the gear; scrolling down hides it.
            if new < -24 || (new < 40 && new < old - 2) {
                if !gearShown { withAnimation(.poyoluMorph) { gearShown = true } }
            } else if new > old + 4, gearShown {
                withAnimation(.poyoluMorph) { gearShown = false }
            }
        }
    }

    // MARK: Grid

    private func grid(_ tabs: [TabRecord]) -> some View {
        let count = StartLayout.clamped(columnSetting)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                PageCard(url: tab.url, title: tab.url == nil ? "Start Page" : tab.displayTitle,
                         site: tab.url == nil ? "Poyolu" : AddressResolver.displayHost(for: tab.url),
                         snapshot: model.webTab(for: tab.id)?.snapshot,
                         profileID: tab.profileID, isPrivate: tab.isPrivate,
                         columns: count,
                         isSelected: tab.id == model.tabs.selectedID,
                         close: { withAnimation(.poyoluLand) { model.close(tab.id) } })
                    .onTapGesture { model.select(tab.id) }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.select(tab.id) }
                    .modifier(FlingToClose { model.close(tab.id) })
                    .cascade(min(index + 4, 12), visible: appeared)
                    .transition(.condense)
                    .contextMenu { cardMenu(tab) }
            }
        }
        .padding(.horizontal, 12)
        .animation(.poyoluLand, value: tabs.map(\.id))
        .animation(.poyoluMorph, value: count)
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
                Label("Move to Tab Group", systemImage: "rectangle.stack")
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
            Text(shown == .privateTabs ? "No private tabs" : "No tabs in \(shownSpace?.name ?? "this group")")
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

    /// Safari's bar: New Tab, the tab group menu, Done.
    private var footer: some View {
        GlassGroup(spacing: 8) {
            HStack(spacing: 10) {
                glassIconButton("plus", shown == .privateTabs ? "New Private Tab" : "New Tab", size: 52, action: newTab)
                groupMenu
                Button(action: dismiss) {
                    Text("Done")
                        .scaledFont(16, weight: .semibold, relativeTo: .callout)
                        .padding(.horizontal, 18)
                        .frame(height: 52)
                        .contentShape(Capsule())
                }
                .buttonStyle(SinkButtonStyle())
                .glassSurface(Capsule(), dark: true)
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

    /// The tab group menu in the middle of the bar.
    private var groupMenu: some View {
        Menu {
            Section {
                Button { show(.privateTabs) } label: {
                    Label("Private (\(model.tabs.tabs(in: .private).count))",
                          systemImage: shown == .privateTabs ? "checkmark" : "eyeglasses")
                }
                ForEach(model.spaces.spaces) { space in
                    Button { show(.space(space.id)) } label: {
                        Label("\(space.name) (\(model.tabsInSpace(space.id).count))",
                              systemImage: shown == .space(space.id) ? "checkmark" : "square.on.square")
                    }
                }
            }
            Section {
                Button {
                    nameText = ""
                    isAddingSpace = true
                } label: {
                    Label("New Empty Tab Group", systemImage: "plus.square.on.square")
                }
                if let space = shownSpace {
                    Button {
                        nameText = space.name
                        renaming = space
                    } label: {
                        Label("Rename \(space.name)", systemImage: "pencil")
                    }
                    if model.spaces.spaces.count > 1 {
                        Button(role: .destructive) {
                            removing = space.id
                        } label: {
                            Label("Delete Tab Group (Tabs Move)", systemImage: "trash")
                        }
                    }
                } else {
                    Button(role: .destructive) {
                        withAnimation(.poyoluLand) {
                            model.closeAllPrivateTabs()
                            model.showPrivateStartPage()
                        }
                    } label: {
                        Label("Close All Private Tabs", systemImage: "xmark")
                    }
                    .disabled(model.tabs.tabs(in: .private).isEmpty || model.isPrivateLocked)
                }
            }
        } label: {
            HStack(spacing: 6) {
                if shown == .privateTabs {
                    Image(systemName: "eyeglasses")
                }
                Text(shownSpace?.name ?? "Private")
                    .scaledFont(16, weight: .semibold, relativeTo: .callout)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .scaledFont(12, weight: .bold, relativeTo: .caption)
                    .opacity(0.7)
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .contentShape(Capsule())
            .glassSurface(Capsule(), tint: shown == .privateTabs ? Theme.privateTint.opacity(0.45) : nil, dark: true)
        }
        .accessibilityLabel("Tab Groups, \(shownSpace?.name ?? "Private")")
    }
}

/// Fling a card sideways to close it: it follows your finger, tips, fades,
/// and flies off.
struct FlingToClose: ViewModifier {
    let close: () -> Void
    @State private var dragX: CGFloat = 0

    func body(content: Content) -> some View {
        content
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
                                withAnimation(.poyoluLand) { close() }
                            }
                        } else {
                            withAnimation(.poyoluLand) { dragX = 0 }
                        }
                    }
            )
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
