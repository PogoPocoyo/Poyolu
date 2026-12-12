import PoyoluCore
import PoyoluSync
import SwiftUI

/// The page menu: a glass card that rises out of the island with the site,
/// the controls placed in the menu, text size, the tracker count, and the
/// full menu under More.
struct PageMenuOverlay: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragY: CGFloat = 0
    @State private var appeared = false

    private let columns = [GridItem(.adaptive(minimum: 74), spacing: 10)]

    var body: some View {
        ZStack(alignment: .bottom) {
            PageObserver(webTab: model.selectedWebTab, record: model.selectedTab) { page in
                card(page)
            }
            .offset(y: max(0, dragY))
            .gesture(
                DragGesture()
                    .onChanged { dragY = $0.translation.height }
                    .onEnded { value in
                        if value.predictedEndTranslation.height > 160 {
                            close()
                        } else {
                            withAnimation(.poyoluLand) { dragY = 0 }
                        }
                    }
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 6)
        }
        // Dock the card at the bottom of the screen, where the island was,
        // however tall it is.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onAppear { appeared = true }
        // Another screen opening from the menu takes over.
        .onChange(of: model.isShowingLibrary || model.isShowingSettings
                  || model.isShowingSyncedTabs || model.isShowingTabSwitcher) { _, opened in
            if opened { close() }
        }
    }

    private func close() {
        withAnimation(.poyoluRecede) { model.isShowingPageMenu = false }
    }

    /// Closes the menu, then runs the control as soon as the card is out of
    /// the way (when its animation is logically complete, not after a guess).
    private func run(_ kind: ToolbarItemKind) {
        closeThen { model.perform(kind) }
    }

    private func closeThen(_ next: @escaping () -> Void) {
        withAnimation(.poyoluRecede, completionCriteria: .logicallyComplete) {
            model.isShowingPageMenu = false
        } completion: {
            next()
        }
    }

    private func card(_ page: PageState) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Capsule()
                .fill(.secondary.opacity(0.5))
                .frame(width: 38, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, -4)
            header(page)
                .cascade(0, visible: appeared)
            let kinds = model.toolbar.kinds(.menu)
            if !kinds.isEmpty {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(Array(kinds.enumerated()), id: \.element) { index, kind in
                        tile(kind, page: page)
                            .cascade(index + 1, visible: appeared)
                    }
                }
            }
            if model.canPinSelectedPage {
                textSizeRow
                    .cascade(kinds.count + 1, visible: appeared)
                trackersRow(page)
                    .cascade(kinds.count + 2, visible: appeared)
                siteRow
                    .cascade(kinds.count + 2, visible: appeared)
            }
            libraryRow
                .cascade(kinds.count + 3, visible: appeared)
            footer
                .cascade(kinds.count + 3, visible: appeared)
        }
        .padding(18)
        .frame(maxWidth: 560)
        .foregroundStyle(.white)
        .glassSurface(RoundedRectangle(cornerRadius: 40, style: .continuous), interactive: false, dark: true)
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func header(_ page: PageState) -> some View {
        HStack(spacing: 12) {
            if page.url != nil {
                Text(SiteMonogram.letter(title: page.displayTitle, url: page.url))
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(SiteMonogram.color(for: page.url).gradient))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: model.selectedMode == .private ? "eyeglasses" : "sparkles")
                    .scaledFont(20, weight: .medium, relativeTo: .title3)
                    .frame(width: 44, height: 44)
                    .glassSurface(Circle(), interactive: false)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(page.url == nil ? "Start Page" : page.displayTitle)
                    .scaledFont(17, weight: .semibold, relativeTo: .body)
                    .lineLimit(1)
                Text(page.url == nil ? (model.selectedMode == .private ? "Private" : model.spaces.current.name) : page.host)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { close() } label: {
                Image(systemName: "xmark")
                    .scaledFont(13, weight: .bold, relativeTo: .footnote)
                    .glassCircle(34)
                    .padding(5)
                    .contentShape(Rectangle())
                    .padding(-5)
            }
            .buttonStyle(SinkButtonStyle())
            .accessibilityLabel("Close Menu")
        }
    }

    @ViewBuilder private func tile(_ kind: ToolbarItemKind, page: PageState) -> some View {
        let enabled = model.isEnabled(kind, page: page)
        let lit = model.isLit(kind)
        let face = VStack(spacing: 6) {
            Image(systemName: model.symbol(for: kind))
                .scaledFont(19, weight: .medium, relativeTo: .title3)
                .symbolEffect(.bounce, value: lit)
            Text(kind.title)
                .scaledFont(11, weight: .medium, relativeTo: .caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 74)
        .foregroundStyle(lit ? Theme.canvas : Color.white)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(lit ? Color.white : Color.white.opacity(0.1))
        }
        .opacity(enabled ? 1 : 0.4)

        if kind == .share, let url = page.url, enabled {
            ShareLink(item: url) { face }
                .buttonStyle(SinkButtonStyle())
        } else {
            Button {
                if kind == .bookmark || kind == .desktop {
                    model.perform(kind) // toggles: stay open and light up
                } else {
                    run(kind)
                }
            } label: { face }
            .buttonStyle(SinkButtonStyle())
            .disabled(!enabled)
            .accessibilityLabel(kind.title)
            .accessibilityAddTraits(lit ? .isSelected : [])
        }
    }

    private var textSizeRow: some View {
        let zoom = model.selectedSitePreferences.zoom ?? 1.0
        return HStack(spacing: 10) {
            Image(systemName: "textformat.size")
                .frame(width: 24)
            Text("Text size")
                .scaledFont(15, weight: .medium, relativeTo: .subheadline)
            Spacer()
            HStack(spacing: 0) {
                Button { model.zoom(by: -1) } label: {
                    Image(systemName: "minus").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Smaller Text")
                Button { model.zoom(by: 0) } label: {
                    Text("\(Int((zoom * 100).rounded()))%")
                        .scaledFont(14, weight: .semibold, monospacedDigits: true, relativeTo: .subheadline)
                        .contentTransition(.numericText())
                        .frame(minWidth: 52, minHeight: 44)
                }
                .accessibilityLabel("Reset Text Size")
                Button { model.zoom(by: 1) } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Larger Text")
            }
            .buttonStyle(.plain)
            .background(Capsule().fill(Color.primary.opacity(0.08)))
            .animation(.poyoluMorph, value: zoom)
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }

    private func trackersRow(_ page: PageState) -> some View {
        let on = model.settings.contentBlocking && model.sitePreferences.blockingEnabled(for: page.url)
        return HStack(spacing: 10) {
            Image(systemName: on ? "shield.lefthalf.filled" : "shield.slash")
                .foregroundStyle(on ? Theme.shieldGreen : Color.secondary)
                .frame(width: 24)
            Text(on ? "Trackers blocked on this page" : "Blocking is off for this site")
                .scaledFont(15, weight: .medium, relativeTo: .subheadline)
            Spacer()
            if on, let webTab = page.webTab {
                BlockedCount(webTab: webTab)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }

    /// This site's own settings, as Quiche keeps them: JavaScript, blocking,
    /// whether the bar takes on its colour, and whether the bar shrinks.
    private var siteRow: some View {
        let blocking = model.settings.contentBlocking && model.sitePreferences.blockingEnabled(for: model.selectedTab?.url)
        let bar = model.selectedSiteBar
        let tinted = bar.tint ?? (model.toolbar.glass == .tinted)
        let shrinks = bar.shrink ?? model.settings.hideToolbarOnScroll
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip("JavaScript", symbol: "curlybraces", on: model.isJavaScriptOnForSelectedSite) {
                    model.toggleJavaScriptForSelectedSite()
                }
                chip("Blocking", symbol: "shield.lefthalf.filled", on: blocking) {
                    model.toggleBlockingForSelectedSite()
                }
                .disabled(!model.settings.contentBlocking)
                chip("Site Color", symbol: "paintpalette", on: tinted) {
                    model.updateSelectedSiteBar { $0.tint = !tinted }
                }
                chip("Shrink Bar", symbol: "arrow.down.right.and.arrow.up.left", on: shrinks) {
                    model.updateSelectedSiteBar { $0.shrink = !shrinks }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .scaledFont(13, weight: .semibold, relativeTo: .footnote)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .foregroundStyle(on ? Theme.canvas : Color.white)
                .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.1)))
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityValue(on ? "On" : "Off")
    }

    /// History, bookmarks, downloads and Settings, each a full page.
    private var libraryRow: some View {
        HStack(spacing: 8) {
            libraryButton("History", symbol: "clock") { model.showLibrary(.history) }
            libraryButton("Bookmarks", symbol: "book") { model.showLibrary(.bookmarks) }
            libraryButton("Downloads", symbol: "arrow.down.circle") { model.showLibrary(.downloads) }
            libraryButton("Settings", symbol: "gearshape") { model.isShowingSettings = true }
        }
    }

    private func libraryButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            closeThen { withAnimation(.poyoluRecede) { action() } }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .scaledFont(17, weight: .medium, relativeTo: .body)
                Text(title)
                    .scaledFont(10, weight: .medium, relativeTo: .caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel(title)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Menu {
                PageMenuContent()
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .scaledFont(15, weight: .medium, relativeTo: .subheadline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Capsule().fill(Color.white.opacity(0.1)))
            }
            Button {
                closeThen { model.isShowingToolbarCustomizer = true }
            } label: {
                Label("Customize Bar", systemImage: "slider.horizontal.3")
                    .scaledFont(15, weight: .medium, relativeTo: .subheadline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .foregroundStyle(Theme.canvas)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(SinkButtonStyle())
        }
        .foregroundStyle(.white)
    }
}

/// The live tracker count, redrawn on its own as it climbs.
private struct BlockedCount: View {
    let webTab: WebTab

    var body: some View {
        Text("\(webTab.blockedCount)")
            .font(.headline.monospacedDigit())
            .contentTransition(.numericText())
            .animation(.poyoluMorph, value: webTab.blockedCount)
    }
}
