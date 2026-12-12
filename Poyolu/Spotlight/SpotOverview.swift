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
    @Namespace private var groupSpace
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
            groupPicker
                .frame(width: W, height: 48)
                .position(x: W / 2, y: rowY + 24)
            SpotCircleButton(symbol: groupsMenu ? "xmark" : "ellipsis", label: "More", size: 48, iconSize: 19,
                             weight: .heavy) {
                withAnimation(Spot.motion) { groupsMenu.toggle() }
            }
            .place(CGRect(x: W - 64, y: rowY, width: 48, height: 48))
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }

    /// Safari's tab-group switch: a glass pill as wide as its labels, the
    /// chosen one lit by a glass highlight that slides between them.
    /// Private is an incognito mark.
    private var groupPicker: some View {
        let segments = HStack(spacing: 2) {
            segment(.privateTabs) {
                IncognitoIcon()
                    .frame(width: 24, height: 24)
                    .padding(.horizontal, 6)
                    .accessibilityLabel("Private")
            }
            ForEach(model.spaces.spaces) { space in
                segment(.space(space.id)) {
                    Text(groupName(space)).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                }
            }
        }
        .padding(4)
        return ViewThatFits(in: .horizontal) {
            segments
                .spotGlass(Capsule())
            ScrollView(.horizontal) {
                segments
            }
            .scrollIndicators(.hidden)
            .frame(width: W - 144)
            .spotGlass(Capsule())
            .clipShape(Capsule())
        }
        .frame(maxWidth: W - 144)
    }

    private func segment<Label: View>(_ section: TabSection, @ViewBuilder label: () -> Label) -> some View {
        let on = shown == section
        return Button {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
                shown = section
                groupsMenu = false
            }
        } label: {
            label()
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.55))
                .padding(.horizontal, 14)
                .frame(minWidth: 52)
                .frame(height: 40)
                .background {
                    if on {
                        Capsule()
                            .fill(Color.white.opacity(0.2))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6))
                            .matchedGeometryEffect(id: "groupHighlight", in: groupSpace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The ··· menu, rising from its button above the bar.
    private var groupsPanel: some View {
        VStack(spacing: 0) {
            groupRow("Done", symbol: "checkmark") { done(shown) }
            Divider().overlay(Color.white.opacity(0.1))
            groupRow("New Empty Tab Group", symbol: "plus.square.on.square") {
                let space = model.spaces.addSpace(named: "Group \(model.spaces.spaces.count)")
                shown = .space(space.id)
                model.showToast("New tab group")
            }
            if !tabs.isEmpty {
                Divider().overlay(Color.white.opacity(0.1))
                groupRow(isPrivate ? "Close All Private Tabs" : "Close All \(tabs.count) Tabs",
                         symbol: "xmark", destructive: true) { closeAll() }
            }
            Divider().overlay(Color.white.opacity(0.1))
            groupRow("Settings", symbol: "gearshape") { model.isShowingSettings = true }
        }
        .padding(.vertical, 6)
        .frame(width: 260)
        .spotDarkGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        // Rises from the ··· button and stays clear of the bar.
        .frame(width: W - 32, height: max(0, rowY - 12 - insets.top), alignment: .bottomTrailing)
        .position(x: W / 2, y: (rowY - 12 + insets.top) / 2)
        .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .bottomTrailing)))
    }

    private func closeAll() {
        let ids = tabs.map(\.id)
        guard let last = ids.last else { return }
        for id in ids.dropLast() { model.close(id) }
        closeTab(last)
    }

    private func groupRow(_ title: String, symbol: String, destructive: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) {
                groupsMenu = false
                action()
            }
        } label: {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 16)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 22)
            }
            .foregroundStyle(destructive ? Color(red: 1, green: 0.42, blue: 0.38) : .white)
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// An incognito mark: a hat over a pair of glasses.
struct IncognitoIcon: View {
    var body: some View {
        Canvas { context, size in
            let k = min(size.width, size.height) / 24
            var hat = Path()
            hat.move(to: CGPoint(x: 5.2 * k, y: 10 * k))
            hat.addLine(to: CGPoint(x: 7 * k, y: 3.6 * k))
            hat.addQuadCurve(to: CGPoint(x: 9.6 * k, y: 3 * k), control: CGPoint(x: 7.6 * k, y: 2.4 * k))
            hat.addQuadCurve(to: CGPoint(x: 14.4 * k, y: 3 * k), control: CGPoint(x: 12 * k, y: 4.2 * k))
            hat.addQuadCurve(to: CGPoint(x: 17 * k, y: 3.6 * k), control: CGPoint(x: 16.4 * k, y: 2.4 * k))
            hat.addLine(to: CGPoint(x: 18.8 * k, y: 10 * k))
            hat.closeSubpath()
            context.fill(hat, with: .foreground)
            context.fill(Path(roundedRect: CGRect(x: 1.5 * k, y: 10.4 * k, width: 21 * k, height: 2.4 * k),
                              cornerRadius: 1.2 * k), with: .foreground)
            var glasses = Path()
            glasses.addEllipse(in: CGRect(x: 3.4 * k, y: 14.2 * k, width: 6.6 * k, height: 6.6 * k))
            glasses.addEllipse(in: CGRect(x: 14 * k, y: 14.2 * k, width: 6.6 * k, height: 6.6 * k))
            glasses.move(to: CGPoint(x: 10 * k, y: 17 * k))
            glasses.addQuadCurve(to: CGPoint(x: 14 * k, y: 17 * k), control: CGPoint(x: 12 * k, y: 15.6 * k))
            context.stroke(glasses, with: .foreground, lineWidth: 1.9 * k)
        }
        .accessibilityHidden(true)
    }
}
