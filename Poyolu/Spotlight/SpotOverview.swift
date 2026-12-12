import PoyoluCore
import SwiftUI

/// The tab grid, as in Safari and the mockup: two columns of page cards
/// with the title and site colour under each, over the dimmed background.
/// Along the bottom: New Tab, the tab group menu and Done. Scroll up at the
/// top to show the Settings gear.
struct SpotOverview: View {
    @Environment(BrowserModel.self) private var model
    let size: CGSize
    let insets: EdgeInsets
    @Binding var cardFrames: [UUID: CGRect]
    /// The card the live page is flying into (or out of): drawn by the
    /// page itself until it lands.
    let hiddenCard: UUID?
    let open: (UUID, CGRect) -> Void
    let done: (TabSection) -> Void
    let newTab: (TabSection) -> Void

    @State private var shown: TabSection = .privateTabs
    @State private var groupsMenu = false
    @State private var gearShown = false

    private var W: CGFloat { size.width }
    private var H: CGFloat { size.height }
    private var rowY: CGFloat { H - max(insets.bottom, 12) - 48 }
    private var isPrivate: Bool { shown == .privateTabs }

    private var tabs: [TabRecord] {
        switch shown {
        case .space(let id): model.tabsInSpace(id)
        case .privateTabs: model.tabs.tabs(in: .private)
        }
    }

    private var currentSection: TabSection {
        model.selectedMode == .private ? .privateTabs : .space(model.spaces.currentID)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(isPrivate ? 0.7 : 0.28)
                .frame(width: W, height: H)
                .onTapGesture { if groupsMenu { withAnimation(Spot.motion) { groupsMenu = false } } }
            grid
            gear
            if groupsMenu { groupsPanel }
            bottomBar
        }
        .frame(width: W, height: H)
        .onChange(of: model.isShowingTabSwitcher) { _, showing in
            if showing {
                shown = model.overviewSection ?? currentSection
                groupsMenu = false
                gearShown = false
            }
        }
        .onAppear { shown = currentSection }
    }

    // MARK: Grid

    private var grid: some View {
        let list = tabs
        let cardWidth = (W - 46) / 2
        return ScrollView {
            if model.isPrivateLocked && isPrivate && !list.isEmpty {
                PrivateLockView()
                    .frame(height: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .padding(.top, 120)
            } else if list.isEmpty {
                emptyState
            } else {
                LazyVGrid(columns: [GridItem(.fixed(cardWidth), spacing: 14), GridItem(.fixed(cardWidth))], spacing: 16) {
                    ForEach(list, id: \.id) { tab in
                        card(tab, width: cardWidth)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.26), value: list.map(\.id))
            }
        }
        .contentMargins(.top, insets.top + 17, for: .scrollContent)
        .contentMargins(.bottom, 130, for: .scrollContent)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.always)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { old, new in
            if new < -24 || (new < 40 && new < old - 4) {
                if !gearShown { withAnimation(Spot.motion) { gearShown = true } }
            } else if new > old + 4, gearShown {
                withAnimation(Spot.motion) { gearShown = false }
            }
        }
        .frame(width: W, height: H)
    }

    private func card(_ tab: TabRecord, width: CGFloat) -> some View {
        let selected = tab.id == model.tabs.selectedID && model.selectedMode == tab.mode
        return VStack(spacing: 0) {
            GeometryReader { proxy in
                ZStack(alignment: .top) {
                    Color.white
                    if tab.url != nil {
                        PagePicture(url: tab.url, snapshot: model.webTab(for: tab.id)?.snapshot)
                    } else {
                        // A start-page tab shows the start page.
                        StartBackdrop()
                            .overlay {
                                PoyoluLogo().frame(width: 28, height: 28)
                            }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(Color.white.opacity(0.9), lineWidth: 3)
                            .padding(-1.5)
                    }
                }
                .shadow(color: .black.opacity(0.4), radius: 14, y: 12)
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .onTapGesture { open(tab.id, proxy.frame(in: .named("spot"))) }
                .onAppear { cardFrames[tab.id] = proxy.frame(in: .named("spot")) }
                .onChange(of: proxy.frame(in: .named("spot"))) { _, frame in cardFrames[tab.id] = frame }
                .overlay(alignment: .topTrailing) {
                    Button {
                        closeTab(tab.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color(red: 0.12, green: 0.12, blue: 0.13).opacity(0.6)))
                            .padding(8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SinkButtonStyle())
                    .accessibilityLabel("Close \(tab.displayTitle)")
                }
                .opacity(hiddenCard == tab.id ? 0 : 1)
            }
            .frame(width: width, height: width * 1.372)
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tab.url == nil ? Color.white.opacity(0.3) : spotSiteColor(tab.url, live: model.webTab(for: tab.id)?.siteColor))
                    .frame(width: 12, height: 12)
                Text(tab.url == nil ? "Start Page" : tab.displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
            .frame(height: 28, alignment: .bottom)
        }
        .contextMenu { cardMenu(tab) }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func cardMenu(_ tab: TabRecord) -> some View {
        if tab.mode == .normal && model.spaces.spaces.count > 1 {
            Menu {
                ForEach(model.spaces.spaces) { space in
                    if space.id != model.spaces.spaceID(for: tab.id) {
                        Button(groupName(space)) { model.moveTab(tab.id, toSpace: space.id) }
                    }
                }
            } label: {
                Label("Move to Tab Group", systemImage: "rectangle.stack")
            }
        }
        if let url = tab.url {
            Button { UIPasteboard.general.url = url } label: { Label("Copy Link", systemImage: "link") }
        }
        Button(role: .destructive) { closeTab(tab.id) } label: { Label("Close Tab", systemImage: "xmark") }
    }

    /// Closes a tab. Once only start pages are left, the grid gives way to
    /// the start page itself, as closing every tab in Safari does.
    private func closeTab(_ id: UUID) {
        withAnimation(.easeOut(duration: 0.26)) { model.close(id) }
        guard tabs.allSatisfy({ $0.url == nil }) else { return }
        if isPrivate, tabs.isEmpty {
            // No private tabs left: back to the normal start page.
            if model.selectedMode == .private, let first = model.sectionTabs.first { model.select(first.id) }
        } else if let blank = tabs.first, blank.id != model.tabs.selectedID {
            model.select(blank.id)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            withAnimation(Spot.motion) { model.isShowingTabSwitcher = false }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: isPrivate ? "lock" : "square.on.square")
                .font(.system(size: 34, weight: .regular))
            Text(isPrivate ? "Private Browsing" : "No tabs in this group")
                .font(.system(size: 22, weight: .bold))
            Text(isPrivate
                 ? "Poyolu won’t remember the pages you visit, your searches or what you fill in once you close these tabs."
                 : "Press + to open a new tab here.")
                .font(.system(size: 15))
                .lineSpacing(3)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.top, 180)
        .frame(width: W - 32)
    }

    // MARK: Top

    private var gear: some View {
        SpotCircleButton(symbol: "gearshape", label: "Settings", size: 44, iconSize: 20) {
            withAnimation(Spot.motion) { model.isShowingSettings = true }
        }
        .place(CGRect(x: W - 64, y: insets.top + 7, width: 44, height: 44))
        .opacity(gearShown ? 1 : 0)
        .offset(y: gearShown ? 0 : -70)
        .allowsHitTesting(gearShown)
        .accessibilityHidden(!gearShown)
    }

    // MARK: Bottom

    private func groupName(_ space: SpaceStore.Space) -> String {
        let name = space.name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { return name }
        let count = model.tabsInSpace(space.id).count
        return "\(count) Tab\(count == 1 ? "" : "s")"
    }

    private var shownName: String {
        switch shown {
        case .privateTabs: "Private"
        case .space(let id): model.spaces.space(id).map(groupName) ?? "Tabs"
        }
    }

    private var bottomBar: some View {
        ZStack(alignment: .topLeading) {
            SpotCircleButton(symbol: "plus", label: isPrivate ? "New private tab" : "New tab", size: 48, iconSize: 19,
                             weight: .bold) { newTab(shown) }
                .place(CGRect(x: 16, y: rowY, width: 48, height: 48))
            Button {
                withAnimation(Spot.motion) { groupsMenu.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text(shownName).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .heavy))
                }
                .foregroundStyle(.white)
                .frame(width: W - 144, height: 48)
                .contentShape(Capsule())
            }
            .buttonStyle(SinkButtonStyle())
            .spotGlass(Capsule())
            .accessibilityLabel("Tab groups, \(shownName)")
            .place(CGRect(x: 72, y: rowY, width: W - 144, height: 48))
            SpotCircleButton(symbol: "checkmark", label: "Done", size: 48, iconSize: 19, weight: .bold) {
                groupsMenu = false
                done(shown)
            }
            .place(CGRect(x: W - 64, y: rowY, width: 48, height: 48))
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }

    private var groupsPanel: some View {
        VStack(spacing: 0) {
            groupRow("Private", symbol: "lock", on: shown == .privateTabs) { shown = .privateTabs }
            ForEach(Array(model.spaces.spaces.enumerated()), id: \.element.id) { index, space in
                Divider().overlay(Color.white.opacity(0.1))
                groupRow(groupName(space), symbol: index == 0 ? "square.on.square" : "list.bullet",
                         on: shown == .space(space.id)) { shown = .space(space.id) }
            }
            Divider().overlay(Color.white.opacity(0.1))
            groupRow("New Empty Tab Group", symbol: "plus", on: false) {
                let space = model.spaces.addSpace(named: "Group \(model.spaces.spaces.count)")
                shown = .space(space.id)
                model.showToast("New tab group")
            }
        }
        .padding(.vertical, 6)
        .frame(width: W - 120)
        .spotDarkGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        // Rises from the group button and stays clear of the bar.
        .frame(width: W, height: max(0, rowY - 12 - insets.top), alignment: .bottom)
        .position(x: W / 2, y: (rowY - 12 + insets.top) / 2)
        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
    }

    private func groupRow(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) {
                action()
                groupsMenu = false
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 22)
                Text(title).font(.system(size: 16)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).opacity(on ? 1 : 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
