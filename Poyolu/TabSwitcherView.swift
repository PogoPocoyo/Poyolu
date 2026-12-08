import PoyoluCore
import SwiftUI
import UIKit

/// The tab overview: the current page's colours drifting behind a stack of
/// glass cards, one per tab, with Normal and Private sections. Opened from
/// the tabs button, by swiping the bar up, or by pinching in on a page.
struct TabSwitcherView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mode: BrowsingMode
    @State private var appeared = false
    @Namespace private var modePill

    init(initialMode: BrowsingMode) {
        _mode = State(initialValue: initialMode)
    }

    private var isLocked: Bool { mode == .private && model.isPrivateLocked }

    var body: some View {
        let tabs = model.tabs.tabs(in: mode)
        ZStack(alignment: .bottom) {
            PageBackdrop(webTab: model.selectedWebTab, fallback: model.anyPageSnapshot())
                .overlay(Color.black.opacity(0.24))
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                modePicker
                    .padding(.top, 14)
                if isLocked && !tabs.isEmpty {
                    Spacer()
                    PrivateLockView()
                        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                        .padding(18)
                    Spacer()
                } else if tabs.isEmpty {
                    Spacer()
                    emptyState
                    Spacer()
                } else {
                    cardStack(tabs)
                }
            }
            .foregroundStyle(Theme.ink)

            dock(tabCount: tabs.count)
        }
        .onAppear { appeared = true }
        .onChange(of: mode) { _, _ in
            appeared = false
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 40_000_000)
                appeared = true
            }
        }
    }

    private func dismiss() {
        model.isShowingTabSwitcher = false
    }

    private var header: some View {
        HStack(alignment: .center) {
            glassIconButton("xmark", "Done", size: 46) { dismiss() }
            Spacer()
            DisplayTitle(text: mode == .private ? "Private\ntabs." : "Your\ntabs.", size: 26, alignment: .center)
                .contentTransition(.interpolate)
                .animation(.poyoluMorph, value: mode)
            Spacer()
            glassIconButton("plus", mode == .private ? "New Private Tab" : "New Tab", size: 46) {
                model.newTab(mode: mode)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach([BrowsingMode.normal, BrowsingMode.private], id: \.self) { option in
                let selected = option == mode
                Button {
                    withAnimation(.poyoluMorph) { mode = option }
                } label: {
                    Text("\(option == .private ? "Private" : "Tabs") \(model.tabs.tabs(in: option).count)")
                        .font(.system(size: 15, weight: .medium))
                        .padding(.horizontal, 18)
                        .frame(height: 38)
                        .foregroundStyle(selected ? Theme.sandInk : Theme.ink)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(Theme.sand)
                                    .matchedGeometryEffect(id: "pill", in: modePill)
                            }
                        }
                }
                .buttonStyle(SinkButtonStyle())
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .glassSurface(Capsule())
    }

    private func cardStack(_ tabs: [TabRecord]) -> some View {
        ScrollView {
            LazyVStack(spacing: -112) {
                ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                    TabStackCard(tab: tab, webTab: model.webTab(for: tab.id),
                                 isSelected: tab.id == model.tabs.selectedID,
                                 select: { model.select(tab.id) },
                                 close: { withAnimation(.poyoluLand) { model.close(tab.id) } })
                        .zIndex(Double(index))
                        .cascade(tabs.count - 1 - index, visible: appeared)
                        .scrollTransition(.interactive, axis: .vertical) { content, phase in
                            content
                                .scaleEffect(1 - abs(phase.value) * 0.07)
                                .blur(radius: phase.value < 0 ? abs(phase.value) * 3 : 0)
                        }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 130)
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(.bottom)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: mode == .private ? "eyeglasses" : "square.on.square")
                .font(.system(size: 30, weight: .light))
            Text(mode == .private ? "No private tabs" : "No tabs")
                .font(.system(size: 22, weight: .light))
            Text(mode == .private
                 ? "Private tabs keep their cookies and storage in memory and are never restored or backed up."
                 : "Tap + to open a tab.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: 340)
        .glassSurface(RoundedRectangle(cornerRadius: 30, style: .continuous), interactive: false, dark: true)
        .transition(.condense)
    }

    private func dock(tabCount: Int) -> some View {
        GlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    model.isShowingSyncedTabs = true
                } label: {
                    Label("Synced", systemImage: "laptopcomputer.and.iphone")
                        .font(.system(size: 15, weight: .medium))
                        .padding(.horizontal, 18)
                        .frame(height: 50)
                        .glassSurface(Capsule())
                }
                if mode == .private && tabCount > 1 && !model.isPrivateLocked {
                    Button {
                        withAnimation(.poyoluLand) { model.closeAllPrivateTabs() }
                    } label: {
                        Text("Close All")
                            .font(.system(size: 15, weight: .medium))
                            .padding(.horizontal, 18)
                            .frame(height: 50)
                            .glassSurface(Capsule(), tint: Color.red.opacity(0.35))
                    }
                    .transition(.condense)
                }
                Button {
                    model.newTab(mode: mode)
                } label: {
                    Label("New Tab", systemImage: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 22)
                        .frame(height: 50)
                        .foregroundStyle(Theme.sandInk)
                        .background(Capsule().fill(Theme.sand))
                }
            }
            .buttonStyle(SinkButtonStyle())
            .foregroundStyle(Theme.ink)
        }
        .padding(.bottom, 6)
        .animation(.poyoluMorph, value: mode)
    }
}

/// One tab in the stack. Tap to open it; fling it sideways to close it.
private struct TabStackCard: View {
    let tab: TabRecord
    let webTab: WebTab?
    let isSelected: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var dragX: CGFloat = 0

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 32, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                GlassMonogram(title: tab.displayTitle, url: tab.url, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.displayTitle)
                        .font(.system(size: 17))
                        .lineLimit(1)
                    Text(tab.url == nil ? "New Tab" : AddressResolver.displayHost(for: tab.url))
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .glassCircle(32)
                }
                .buttonStyle(SinkButtonStyle())
                .accessibilityLabel("Close \(tab.displayTitle)")
            }
            CardPreview(webTab: webTab, tab: tab)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .padding(14)
        .frame(height: 250)
        .glassSurface(shape, dark: true)
        .overlay {
            if isSelected {
                shape.stroke(Theme.sand.opacity(0.85), lineWidth: 1.6)
            }
        }
        .contentShape(shape)
        .onTapGesture(perform: select)
        .offset(x: dragX)
        .rotationEffect(.degrees(Double(dragX / 16)), anchor: .bottom)
        .opacity(1 - Double(min(abs(dragX) / 420, 0.6)))
        .simultaneousGesture(
            DragGesture(minimumDistance: 22)
                .onChanged { value in
                    if abs(value.translation.width) > abs(value.translation.height) * 1.3 {
                        dragX = value.translation.width
                    }
                }
                .onEnded { value in
                    let fling = value.predictedEndTranslation.width
                    if abs(dragX) > 20, abs(fling) > 170 {
                        withAnimation(.easeIn(duration: 0.2)) {
                            dragX = fling < 0 ? -640 : 640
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
        @ObservedObject var webTab: WebTab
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

    var body: some View {
        if let webTab {
            Live(webTab: webTab, fallback: fallback)
        } else {
            DriftBackground(image: fallback)
        }
    }

    private struct Live: View {
        @ObservedObject var webTab: WebTab
        let fallback: UIImage?

        var body: some View {
            DriftBackground(image: webTab.snapshot ?? fallback)
        }
    }
}
