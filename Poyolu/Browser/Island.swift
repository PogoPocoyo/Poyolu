import PoyoluCore
import SwiftUI
import UIKit
import WebKit

// MARK: - Page state

/// What the island and menu show about the selected page.
struct PageState {
    var url: URL?
    var title = ""
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var siteColor: UIColor?
    /// The live page, for the few views that follow fast-changing values
    /// (load progress, blocked count) themselves, so the whole island isn't
    /// redrawn on every progress tick.
    var webTab: WebTab?

    init(record: TabRecord?) {
        url = record?.url
        title = record?.title ?? ""
    }

    @MainActor
    init(webTab: WebTab, record: TabRecord?) {
        url = webTab.url ?? record?.url
        title = webTab.title.isEmpty ? (record?.title ?? "") : webTab.title
        canGoBack = webTab.canGoBack
        canGoForward = webTab.canGoForward
        isLoading = webTab.isLoading
        siteColor = webTab.siteColor
        self.webTab = webTab
    }

    var host: String { AddressResolver.displayHost(for: url) }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? host : trimmed
    }
}

/// Re-renders its content whenever the selected page's state changes.
struct PageObserver<Content: View>: View {
    let webTab: WebTab?
    var record: TabRecord?
    @ViewBuilder var content: (PageState) -> Content

    var body: some View {
        if let webTab {
            LivePage(webTab: webTab, record: record, content: content)
        } else {
            content(PageState(record: record))
        }
    }
}

private struct LivePage<Content: View>: View {
    let webTab: WebTab
    let record: TabRecord?
    let content: (PageState) -> Content

    var body: some View {
        content(PageState(webTab: webTab, record: record))
    }
}

// MARK: - Look

extension UIColor {
    /// Whether dark text reads better on this colour.
    var prefersDarkInk: Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return false }
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.6
    }
}

/// The island's material and ink for the chosen glass and the page.
struct IslandLook {
    var tint: Color?
    var clear = false
    var dark = false
    var ink: Color = .primary

    init(glass: IslandGlass, siteColor: UIColor?, isPrivate: Bool) {
        if isPrivate {
            tint = Theme.privateTint.opacity(0.55)
            ink = .white
            return
        }
        switch glass {
        case .tinted:
            if let siteColor {
                tint = Color(uiColor: siteColor).opacity(0.62)
                ink = siteColor.prefersDarkInk ? Color.black.opacity(0.85) : .white
            }
        case .clear:
            clear = true
        case .smoke:
            tint = Color.black.opacity(0.5)
            dark = true
            ink = .white
        }
    }
}

// MARK: - Actions

extension BrowserModel {
    /// Runs a toolbar control (from the island or the page menu).
    func perform(_ kind: ToolbarItemKind) {
        switch kind {
        case .pill: focusAddressBar()
        case .back: goBack()
        case .forward: goForward()
        case .menu: isShowingPageMenu = true
        case .tabs: showTabOverview()
        case .reader: showReader()
        case .bookmark: togglePinForSelectedPage()
        case .newTab: newTab(mode: selectedMode)
        case .desktop: toggleDesktopSite()
        case .find: findInPage()
        case .share: isShowingShare = true
        case .reload: reloadOrStop()
        }
    }

    func isLit(_ kind: ToolbarItemKind) -> Bool {
        switch kind {
        case .bookmark: isSelectedPagePinned
        case .desktop: selectedSitePreferences.desktopSite ?? false
        default: false
        }
    }

    func isEnabled(_ kind: ToolbarItemKind, page: PageState) -> Bool {
        switch kind {
        case .back: page.canGoBack
        case .forward: page.canGoForward
        case .share, .reader, .bookmark, .desktop, .find: canPinSelectedPage
        default: true
        }
    }

    func symbol(for kind: ToolbarItemKind) -> String {
        switch kind {
        case .bookmark: isSelectedPagePinned ? "pin.fill" : "pin"
        default: kind.symbol
        }
    }
}

// MARK: - Island

/// The floating Liquid Glass toolbar. Its controls, rows and glass are
/// chosen in Customize Toolbar; while scrolling down it condenses into a
/// small pill showing the site.
struct Island: View {
    @Environment(BrowserModel.self) private var model
    var collapsed = false
    /// Landscape phones keep to one row, whatever the setting.
    var oneRowOnly = false
    var expand: () -> Void = {}

    var body: some View {
        PageObserver(webTab: model.selectedWebTab, record: model.selectedTab) { page in
            IslandBody(page: page, collapsed: collapsed, oneRowOnly: oneRowOnly, expand: expand)
        }
        // The bar follows the text size setting, up to the size its
        // fixed-height controls can hold.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private struct IslandBody: View {
    @Environment(BrowserModel.self) private var model
    let page: PageState
    let collapsed: Bool
    let oneRowOnly: Bool
    let expand: () -> Void
    @Namespace private var glassSpace

    private var config: ToolbarConfig { model.toolbar }
    private var look: IslandLook {
        // A site can opt out of (or into) taking on its colour.
        let tint = model.selectedSiteBar.tint
        var glass = config.glass
        if tint == false, glass == .tinted { glass = .smoke }
        if tint == true { glass = .tinted }
        return IslandLook(glass: glass, siteColor: page.siteColor, isPrivate: model.selectedMode == .private)
    }

    var body: some View {
        Group {
            if config.layout == .floating {
                floating.transition(.condense)
            } else if collapsed {
                mini.transition(.condense)
            } else if config.layout == .twoRow && !oneRowOnly {
                twoRow.transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                oneRow.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .foregroundStyle(look.ink)
        .animation(.poyoluMorph, value: config)
        .animation(.poyoluFade, value: page.siteColor)
    }

    // MARK: Layouts

    /// Each control is its own piece of Liquid Glass floating over the page:
    /// round buttons either side of the address pill, with clear space
    /// between them. They share one glass container, so while scrolling down
    /// they morph into the small site pill, and pull apart again when it's
    /// tapped; the container's blending distance is smaller than the gaps,
    /// so at rest they never touch.
    private var floating: some View {
        let kinds = config.kinds(.island)
        return GlassGroup(spacing: 2) {
            HStack(spacing: 12) {
                if collapsed {
                    floatingMini
                        .glassID(ToolbarItemKind.pill.rawValue, in: glassSpace)
                } else {
                    ForEach(kinds) { kind in
                        floatingPiece(kind)
                            .glassID(kind.rawValue, in: glassSpace)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func floatingPiece(_ kind: ToolbarItemKind) -> some View {
        if kind == .pill {
            AddressPill(page: page, look: look, showsReader: false, compact: true, bare: true)
                .frame(height: Self.pieceSize)
                .glassSurface(Capsule(), tint: look.tint, dark: look.dark, clear: look.clear)
                .overlay {
                    if let webTab = page.webTab { LoadingHalo(webTab: webTab) }
                }
        } else {
            Group {
                if kind == .tabs {
                    TabsCountButton()
                } else {
                    control(kind)
                }
            }
            .frame(width: Self.pieceSize, height: Self.pieceSize)
            .contentShape(Circle())
            .glassSurface(Circle(), tint: look.tint, dark: look.dark, clear: look.clear)
        }
    }

    /// The floating pieces' height: a little larger than the 44-point touch
    /// target, like the round buttons of Apple's own apps.
    static let pieceSize: CGFloat = 52

    private var floatingMini: some View {
        Button(action: expand) {
            HStack(spacing: 5) {
                if model.selectedMode == .private {
                    Image(systemName: "eyeglasses")
                } else if page.url?.scheme == "https" {
                    Image(systemName: "lock.fill").scaledFont(9, weight: .semibold, relativeTo: .caption2)
                }
                Text(page.url == nil ? "Start" : page.host)
                    .lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 18)
            .frame(height: 36)
            .contentShape(Capsule())
        }
        .buttonStyle(SinkButtonStyle())
        .glassSurface(Capsule(), tint: look.tint, dark: look.dark, clear: look.clear)
        // Drawn at 36 points, tappable at 44.
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .padding(.vertical, -4)
        .accessibilityLabel("Show toolbar")
    }

    private var twoRow: some View {
        let others = config.kinds(.island).filter { $0 != .pill }
        return VStack(spacing: 4) {
            AddressPill(page: page, look: look, showsReader: config.placement(of: .reader) != .island)
            if !others.isEmpty {
                HStack(spacing: 0) {
                    ForEach(others) { kind in
                        control(kind)
                            .frame(maxWidth: .infinity)
                            .transition(.condense)
                    }
                }
            }
        }
        .padding(7)
        .glassSurface(RoundedRectangle(cornerRadius: 30, style: .continuous),
                      tint: look.tint, dark: look.dark, clear: look.clear)
        .contextMenu { islandMenu }
    }

    private var oneRow: some View {
        let kinds = config.kinds(.island)
        let pillIndex = kinds.firstIndex(of: .pill) ?? kinds.count
        let before = Array(kinds.prefix(pillIndex))
        let after = Array(kinds.dropFirst(pillIndex + 1))
        return HStack(spacing: 2) {
            ForEach(before) { kind in
                control(kind).transition(.condense)
            }
            AddressPill(page: page, look: look, showsReader: false, compact: true)
            ForEach(after) { kind in
                control(kind).transition(.condense)
            }
        }
        .padding(5)
        .glassSurface(Capsule(), tint: look.tint, dark: look.dark, clear: look.clear)
        .contextMenu { islandMenu }
    }

    private var mini: some View {
        Button(action: expand) {
            HStack(spacing: 5) {
                if model.selectedMode == .private {
                    Image(systemName: "eyeglasses")
                } else if page.url?.scheme == "https" {
                    Image(systemName: "lock.fill").scaledFont(9, weight: .semibold, relativeTo: .caption2)
                }
                Text(page.url == nil ? "Start" : page.host)
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .glassSurface(Capsule(), tint: look.tint, dark: look.dark, clear: look.clear)
            // Drawn at 32 points, tappable at 44.
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .padding(.vertical, -6)
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel("Show toolbar")
    }

    @ViewBuilder private var islandMenu: some View {
        Button { model.isShowingToolbarCustomizer = true } label: {
            Label("Customize Navigation Bar…", systemImage: "slider.horizontal.3")
        }
        Menu {
            ForEach(ToolbarConfig.Preset.allCases) { preset in
                Button(preset.title) { model.toolbar.apply(preset) }
            }
        } label: {
            Label("Presets", systemImage: "square.grid.2x2")
        }
        Picker(selection: Binding(get: { model.toolbar.glass }, set: { model.toolbar.glass = $0 })) {
            ForEach(IslandGlass.allCases) { Text($0.title).tag($0) }
        } label: {
            Label("Glass", systemImage: "drop")
        }
    }

    // MARK: Controls

    @ViewBuilder private func control(_ kind: ToolbarItemKind) -> some View {
        switch kind {
        case .pill:
            AddressPill(page: page, look: look, showsReader: false, compact: true)
        case .share:
            if let url = page.url, model.canPinSelectedPage {
                ShareLink(item: url) { IslandIcon(symbol: kind.symbol) }
                    .accessibilityLabel("Share")
            } else {
                IslandIcon(symbol: kind.symbol).opacity(0.35).accessibilityHidden(true)
            }
        case .tabs:
            TabsCountButton()
        case .back, .forward:
            let enabled = model.isEnabled(kind, page: page)
            Button {
                model.perform(kind)
            } label: {
                IslandIcon(symbol: model.symbol(for: kind))
            }
            .buttonStyle(SinkButtonStyle())
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)
            .accessibilityLabel(kind.title)
            .contextMenu {
                // Press and hold for this tab's history, as in Safari.
                if let webView = page.webTab?.webView {
                    let list = kind == .back ? Array(webView.backForwardList.backList.reversed())
                                             : webView.backForwardList.forwardList
                    ForEach(Array(list.prefix(15).enumerated()), id: \.offset) { _, item in
                        Button {
                            webView.go(to: item)
                        } label: {
                            Text(item.title?.isEmpty == false ? item.title! : AddressResolver.displayHost(for: item.url))
                        }
                    }
                }
            }
        default:
            let enabled = model.isEnabled(kind, page: page)
            Button {
                model.perform(kind)
            } label: {
                IslandIcon(symbol: model.symbol(for: kind), lit: model.isLit(kind))
            }
            .buttonStyle(SinkButtonStyle())
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.35)
            .accessibilityLabel(kind.title)
        }
    }
}

/// An icon at the island's touch size.
struct IslandIcon: View {
    let symbol: String
    var lit = false

    var body: some View {
        Image(systemName: symbol)
            .scaledFont(18, weight: .medium, relativeTo: .title3)
            .symbolEffect(.bounce, value: lit)
            .frame(width: 44, height: 44)
            .background {
                if lit {
                    Circle().fill(Color.accentColor.opacity(0.28)).frame(width: 38, height: 38)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .animation(.poyoluMorph, value: lit)
    }
}

/// The tabs button: a count in a rounded square. Press and hold for new
/// and close, as in Safari.
private struct TabsCountButton: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        let count = model.sectionTabs.count
        Button {
            model.showTabOverview()
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(lineWidth: 1.7)
                    .frame(width: 22, height: 22)
                Text(count > 99 ? "∞" : "\(count)")
                    .scaledFont(11, weight: .semibold, design: .rounded, relativeTo: .caption2)
                    .contentTransition(.numericText())
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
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

// MARK: - Address pill

/// The pill: site and padlock (tap to search), the reader button and
/// reload. A point of light runs round its rim while the page loads.
private struct AddressPill: View {
    @Environment(BrowserModel.self) private var model
    let page: PageState
    let look: IslandLook
    var showsReader: Bool
    var compact = false
    /// On its own piece of glass: no inner fill, and the loading light runs
    /// round the glass instead.
    var bare = false

    private var isPrivate: Bool { model.selectedMode == .private }
    private var hasPage: Bool { page.url != nil }

    var body: some View {
        HStack(spacing: 2) {
            if showsReader && model.canPinSelectedPage {
                Button { model.showReader() } label: {
                    Text("aA")
                        .scaledFont(15, weight: .semibold, relativeTo: .subheadline)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(SinkButtonStyle())
                .accessibilityLabel("Reader")
                .transition(.condense)
            }
            Button { model.focusAddressBar() } label: {
                HStack(spacing: 5) {
                    if isPrivate {
                        Image(systemName: "eyeglasses")
                            .scaledFont(13, weight: .semibold, relativeTo: .footnote)
                    } else if hasPage {
                        Image(systemName: page.url?.scheme == "https" ? "lock.fill" : "lock.slash")
                            .scaledFont(11, weight: .semibold, relativeTo: .caption2)
                            .opacity(0.75)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .scaledFont(14, weight: .semibold, relativeTo: .subheadline)
                            .opacity(0.7)
                    }
                    Text(label)
                        .scaledFont(compact ? 15 : 16, weight: hasPage ? .medium : .regular, relativeTo: .callout)
                        .lineLimit(1)
                        .opacity(hasPage ? 1 : 0.7)
                        .contentTransition(.opacity)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasPage ? "Address, \(label)" : "Search or enter address")
            if hasPage {
                Button { model.reloadOrStop() } label: {
                    Image(systemName: page.isLoading ? "xmark" : "arrow.clockwise")
                        .scaledFont(14, weight: .semibold, relativeTo: .subheadline)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(SinkButtonStyle())
                .accessibilityLabel(page.isLoading ? "Stop" : "Reload")
            } else if showsReader {
                Color.clear.frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 2)
        .frame(minWidth: compact ? 120 : nil)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, bare ? 6 : 0)
        .background(Capsule().fill(look.ink.opacity(bare ? 0 : 0.09)))
        .overlay {
            if !bare, let webTab = page.webTab { LoadingHalo(webTab: webTab) }
        }
        .animation(.poyoluMorph, value: hasPage)
        .modifier(PillHold(action: model.toolbar.holdAction) {
            if let url = page.url {
                Button { model.copySelectedLink() } label: { Label("Copy Link", systemImage: "link") }
                ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
            }
            if UIPasteboard.general.hasStrings {
                Button {
                    if let text = UIPasteboard.general.string { model.submitAddress(text) }
                } label: {
                    Label("Paste and Go", systemImage: "doc.on.clipboard")
                }
            }
            Button { model.isShowingToolbarCustomizer = true } label: {
                Label("Customize Navigation Bar…", systemImage: "slider.horizontal.3")
            }
        })
    }

    private var label: String {
        guard page.url != nil else { return "Search or enter address" }
        return model.toolbar.address == .title ? page.displayTitle : page.host
    }
}

/// While a page loads, a point of light runs round the pill's rim, its
/// trail growing as the page arrives.
private struct LoadingHalo: View {
    let webTab: WebTab

    var body: some View {
        let progress = webTab.progress
        let isLoading = webTab.isLoading
        let head = max(0.04, progress)
        Capsule()
            .trim(from: max(0, head - 0.22), to: head)
            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .shadow(color: Color.accentColor.opacity(0.9), radius: 6)
            .opacity(isLoading ? 1 : 0)
            .animation(.easeOut(duration: 0.3), value: progress)
            .animation(.easeOut(duration: 0.45), value: isLoading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Press and hold on the address: the menu, or the action chosen in
/// Customize Navigation Bar.
private struct PillHold<MenuContent: View>: ViewModifier {
    @Environment(BrowserModel.self) private var model
    let action: HoldAction
    @ViewBuilder var menu: () -> MenuContent

    func body(content: Content) -> some View {
        if action == .off {
            content.contextMenu { menu() }
        } else {
            content.simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    switch action {
                    case .copyLink: model.copySelectedLink()
                    case .reload: model.reloadOrStop()
                    case .editAddress: model.focusAddressBar()
                    case .off: break
                    }
                })
        }
    }
}
