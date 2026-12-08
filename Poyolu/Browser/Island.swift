import PoyoluCore
import SwiftUI
import UIKit

// MARK: - Page state

/// What the island and menu show about the selected page.
struct PageState {
    var url: URL?
    var title = ""
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var progress: Double = 0
    var siteColor: UIColor?
    var blockedCount = 0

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
        progress = webTab.progress
        siteColor = webTab.siteColor
        blockedCount = webTab.blockedCount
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
    @ObservedObject var webTab: WebTab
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
        case .share: break // a ShareLink handles sharing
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
/// chosen in Customise Toolbar; while scrolling down it condenses into a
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
    }
}

private struct IslandBody: View {
    @Environment(BrowserModel.self) private var model
    let page: PageState
    let collapsed: Bool
    let oneRowOnly: Bool
    let expand: () -> Void

    private var config: ToolbarConfig { model.toolbar }
    private var look: IslandLook {
        IslandLook(glass: config.glass, siteColor: page.siteColor, isPrivate: model.selectedMode == .private)
    }

    var body: some View {
        Group {
            if collapsed {
                mini.transition(.condense)
            } else if config.layout == .twoRow && !oneRowOnly {
                twoRow.transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                oneRow.transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .foregroundStyle(look.ink)
        .animation(.poyoluMorph, value: config)
        .animation(.easeInOut(duration: 0.45), value: page.siteColor)
    }

    // MARK: Layouts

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
                    Image(systemName: "lock.fill").font(.system(size: 9, weight: .semibold))
                }
                Text(page.url == nil ? "Start" : page.host)
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 16)
            .frame(height: 32)
            .glassSurface(Capsule(), tint: look.tint, dark: look.dark, clear: look.clear)
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel("Show toolbar")
    }

    @ViewBuilder private var islandMenu: some View {
        Button { model.isShowingToolbarCustomizer = true } label: {
            Label("Customise Toolbar…", systemImage: "slider.horizontal.3")
        }
        Menu {
            ForEach(ToolbarConfig.Preset.allCases) { preset in
                Button(preset.title) { model.toolbar = ToolbarConfig.preset(preset) }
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
            .font(.system(size: 18, weight: .medium))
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
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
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

    private var isPrivate: Bool { model.selectedMode == .private }
    private var hasPage: Bool { page.url != nil }

    var body: some View {
        HStack(spacing: 2) {
            if showsReader && model.canPinSelectedPage {
                Button { model.showReader() } label: {
                    Text("aA")
                        .font(.system(size: 15, weight: .semibold))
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
                            .font(.system(size: 13, weight: .semibold))
                    } else if hasPage {
                        Image(systemName: page.url?.scheme == "https" ? "lock.fill" : "lock.slash")
                            .font(.system(size: 11, weight: .semibold))
                            .opacity(0.75)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .opacity(0.7)
                    }
                    Text(label)
                        .font(.system(size: compact ? 15 : 16, weight: hasPage ? .medium : .regular))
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
                        .font(.system(size: 14, weight: .semibold))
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
        .background(Capsule().fill(look.ink.opacity(0.09)))
        .overlay { LoadingHalo(progress: page.progress, isLoading: page.isLoading) }
        .animation(.poyoluMorph, value: hasPage)
        .contextMenu {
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
                Label("Customise Toolbar…", systemImage: "slider.horizontal.3")
            }
        }
    }

    private var label: String {
        guard page.url != nil else { return "Search or enter address" }
        return model.toolbar.address == .title ? page.displayTitle : page.host
    }
}

/// While a page loads, a point of light runs round the pill's rim, its
/// trail growing as the page arrives.
private struct LoadingHalo: View {
    let progress: Double
    let isLoading: Bool

    var body: some View {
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
