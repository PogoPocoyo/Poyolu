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
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { close() }
                .accessibilityHidden(true)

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

    /// Closes the menu, then runs the control once the card is out of the way.
    private func run(_ kind: ToolbarItemKind) {
        close()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            model.perform(kind)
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
        .glassSurface(RoundedRectangle(cornerRadius: 34, style: .continuous), interactive: false)
    }

    private func header(_ page: PageState) -> some View {
        HStack(spacing: 12) {
            if page.url != nil {
                SiteMonogram(title: page.displayTitle, url: page.url, size: 44)
            } else {
                Image(systemName: model.selectedMode == .private ? "eyeglasses" : "sparkles")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44)
                    .glassSurface(Circle(), interactive: false)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(page.url == nil ? "Start Page" : page.displayTitle)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1)
                Text(page.url == nil ? (model.selectedMode == .private ? "Private" : model.spaces.current.name) : page.host)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { close() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .glassCircle(34)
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
                .font(.system(size: 19, weight: .medium))
                .symbolEffect(.bounce, value: lit)
            Text(kind.title)
                .font(.system(size: 11, weight: .medium))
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
                .font(.system(size: 15, weight: .medium))
            Spacer()
            HStack(spacing: 0) {
                Button { model.zoom(by: -1) } label: {
                    Image(systemName: "minus").frame(width: 40, height: 34)
                }
                .accessibilityLabel("Smaller Text")
                Button { model.zoom(by: 0) } label: {
                    Text("\(Int((zoom * 100).rounded()))%")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .frame(minWidth: 52, minHeight: 34)
                }
                .accessibilityLabel("Reset Text Size")
                Button { model.zoom(by: 1) } label: {
                    Image(systemName: "plus").frame(width: 40, height: 34)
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
                .font(.system(size: 15, weight: .medium))
            Spacer()
            if on {
                Text("\(page.blockedCount)")
                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.poyoluMorph, value: page.blockedCount)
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
                    .font(.system(size: 15, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
            Button {
                close()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(280))
                    model.isShowingToolbarCustomizer = true
                }
            } label: {
                Label("Customise Toolbar", systemImage: "slider.horizontal.3")
                    .font(.system(size: 15, weight: .medium))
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
