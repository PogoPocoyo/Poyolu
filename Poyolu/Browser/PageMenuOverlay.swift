import PoyoluCore
import PoyoluSync
import SwiftUI

/// The page menu: a glass card that rises out of the island with the site,
/// the controls placed in the menu, text size, the tracker count, and the
/// full menu under More.
struct PageMenuOverlay: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var dragY: CGFloat = 0
    @State private var appeared = false
    @AppStorage(PoyoluMaterial.storageKey) private var material = PoyoluMaterial.standard.rawValue

    /// The glass redesign draws the menu as a pane of smoked glass with
    /// white text, whatever the system appearance.
    private var isSmoked: Bool { material == PoyoluMaterial.glassmorphism.rawValue }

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
        .onChange(of: model.isShowingHistory || model.isShowingDownloads || model.isShowingSettings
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
            }
            footer
                .cascade(kinds.count + 3, visible: appeared)
        }
        .padding(18)
        .frame(maxWidth: 560)
        .glassSurface(RoundedRectangle(cornerRadius: 34, style: .continuous), interactive: false, dark: isSmoked)
        .environment(\.colorScheme, isSmoked ? .dark : colorScheme)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func header(_ page: PageState) -> some View {
        HStack(spacing: 12) {
            if page.url != nil {
                GlassTile(title: page.displayTitle, url: page.url, size: 44)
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
        .frame(height: 70)
        .foregroundStyle(lit ? Color.white : Color.primary)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(lit ? Color.accentColor : Color.primary.opacity(0.07))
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
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func trackersRow(_ page: PageState) -> some View {
        let on = model.settings.contentBlocking && model.sitePreferences.blockingEnabled(for: page.url)
        return HStack(spacing: 10) {
            Image(systemName: on ? "shield.lefthalf.filled" : "shield.slash")
                .foregroundStyle(on ? Color.green : Color.secondary)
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
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Menu {
                PageMenuContent()
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .scaledFont(15, weight: .medium, relativeTo: .subheadline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            Button {
                closeThen { model.isShowingToolbarCustomizer = true }
            } label: {
                Label("Customize Toolbar", systemImage: "slider.horizontal.3")
                    .scaledFont(15, weight: .medium, relativeTo: .subheadline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .foregroundStyle(Theme.sandInk)
                    .background(Capsule().fill(Theme.sand))
            }
            .buttonStyle(SinkButtonStyle())
        }
        .foregroundStyle(.primary)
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
