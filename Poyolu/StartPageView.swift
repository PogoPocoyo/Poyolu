import PoyoluCore
import SwiftUI

/// The start page, laid out like a welcome screen: Poyolu's mark, a big
/// "Welcome to Poyolu", and a glass search bar that glides down into the
/// bottom bar when tapped. The bottom bar itself stays hidden here. Pull
/// down (scroll up) to show the tabs button and the Settings gear. An
/// optional strip of tilted open-tab cards drifts right to left beneath.
struct StartPageView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(StartLook.welcomeKey) private var showsWelcome = true
    @AppStorage(StartLook.tabsStripKey) private var showsTabsStrip = false
    @AppStorage(StartLook.backgroundKey) private var background = StartBackground.haze.rawValue
    @State private var revealed = false
    @State private var gliding = false
    @State private var appeared = false
    @State private var pillFrame: CGRect = .zero

    private var isPrivate: Bool { model.selectedMode == .private }
    private var stripTabs: [TabRecord] {
        model.sectionTabs.filter { $0.url != nil && $0.id != model.tabs.selectedID }
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                StartBackdrop()
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        welcome
                            .cascade(0, visible: appeared)
                        searchPill(screen: proxy)
                            .padding(.top, 34)
                            .cascade(1, visible: appeared)
                        if isPrivate {
                            Label("Private: pages you visit aren't saved.", systemImage: "eyeglasses")
                                .scaledFont(13, weight: .medium, relativeTo: .footnote)
                                .foregroundStyle(.white.opacity(0.7))
                                .padding(.top, 14)
                        }
                        Spacer(minLength: 0)
                        if showsTabsStrip && !stripTabs.isEmpty {
                            TiltedTabStrip(tabs: stripTabs)
                                .padding(.bottom, 40)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height)
                    .animation(.poyoluMorph, value: stripTabs.count)
                }
                .scrollBounceBehavior(.always)
                .scrollIndicators(.hidden)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { old, new in
                    if new < -28, !revealed {
                        withAnimation(.poyoluMorph) { revealed = true }
                    } else if new > old + 6, new > 0, revealed {
                        withAnimation(.poyoluMorph) { revealed = false }
                    }
                }
                topControls
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
        .onChange(of: model.isShowingSearch) { _, showing in
            if !showing { withAnimation(.poyoluMorph) { gliding = false } }
        }
    }

    // MARK: Pieces

    private var welcome: some View {
        VStack(spacing: 18) {
            PoyoluMark()
                .frame(width: 64, height: 64)
            if showsWelcome {
                VStack(spacing: 2) {
                    Text(isPrivate ? "Browsing privately in" : "Welcome to")
                        .scaledFont(22, weight: .regular, relativeTo: .title3)
                        .foregroundStyle(.white.opacity(0.78))
                    Text("Poyolu")
                        .scaledFont(46, weight: .semibold, relativeTo: .largeTitle)
                        .tracking(-1)
                }
                .shadow(color: .black.opacity(background == StartBackground.spotlight.rawValue ? 0.25 : 0), radius: 12)
                .multilineTextAlignment(.center)
            }
        }
    }

    /// Tapping it sends it gliding down to where the bottom bar lives, and
    /// search opens from there.
    private func searchPill(screen proxy: GeometryProxy) -> some View {
        let bottom = proxy.frame(in: .global).maxY + proxy.safeAreaInsets.bottom
        let glide = gliding && pillFrame != .zero ? bottom - 34 - pillFrame.midY : 0
        return Button {
            guard !gliding else { return }
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .poyoluMorph) { gliding = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 60 : 220))
                model.focusAddressBar()
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isPrivate ? "eyeglasses" : "magnifyingglass")
                    .scaledFont(16, weight: .semibold, relativeTo: .callout)
                    .opacity(0.75)
                Text("Search or enter address")
                    .scaledFont(17, relativeTo: .body)
                    .opacity(0.78)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: 54)
            .contentShape(Capsule())
        }
        .buttonStyle(SinkButtonStyle())
        .glassSurface(Capsule(), tint: isPrivate ? Theme.privateTint.opacity(0.4) : nil, clear: true)
        .frame(maxWidth: 520)
        .padding(.horizontal, gliding ? 10 : 28)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if !gliding { pillFrame = frame }
        }
        .offset(y: glide)
        .opacity(model.isShowingSearch ? 0 : 1)
        .accessibilityLabel("Search or enter address")
    }

    /// The tabs button and the Settings gear, shown after pulling down.
    private var topControls: some View {
        HStack {
            glassIconButton("square.on.square", "Tabs", size: 44) { model.showTabOverview() }
            Spacer()
            glassIconButton("gearshape", "Settings", size: 44) {
                withAnimation(.poyoluRecede) { model.isShowingSettings = true }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .opacity(revealed ? 1 : 0)
        .offset(y: revealed ? 0 : -16)
        .allowsHitTesting(revealed)
        .accessibilityHidden(!revealed)
    }
}

/// Poyolu's own mark: a glass drop with a soft spark of light.
struct PoyoluMark: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.55)],
                                     startPoint: .top, endPoint: .bottom))
            Circle()
                .fill(RadialGradient(colors: [Color(red: 1, green: 0.86, blue: 0.62), .clear],
                                     center: UnitPoint(x: 0.32, y: 0.3), startRadius: 0, endRadius: 26))
            Image(systemName: "sparkle")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.75))
        }
        .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
        .accessibilityHidden(true)
    }
}

/// Open tabs as tilted cards, drifting slowly from right to left. Tap one
/// to go to it.
private struct TiltedTabStrip: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tabs: [TabRecord]

    private static let tilts: [Double] = [-6, 4, -2.5, 7, -4.5, 2.5, -7, 5]
    private static let cardWidth: CGFloat = 112
    private static let gap: CGFloat = 16

    var body: some View {
        let stride = Self.cardWidth + Self.gap
        let loop = stride * CGFloat(tabs.count)
        // Repeat the cards so the drift never runs out, however few there are.
        let copies = max(2, Int((430 / max(loop, 1)).rounded(.up)) + 1)
        TimelineView(.animation(paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let shift = reduceMotion ? 0 : CGFloat((time * 22).truncatingRemainder(dividingBy: Double(loop)))
            HStack(spacing: Self.gap) {
                ForEach(0..<copies, id: \.self) { copy in
                    ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                        card(tab, tilt: Self.tilts[(index + copy * 3) % Self.tilts.count])
                    }
                }
            }
            .offset(x: -shift + 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 190)
        .clipped()
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                     .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                             startPoint: .leading, endPoint: .trailing))
    }

    private func card(_ tab: TabRecord, tilt: Double) -> some View {
        Button { model.select(tab.id) } label: {
            PageCard(url: tab.url, title: tab.displayTitle, site: AddressResolver.displayHost(for: tab.url),
                     snapshot: model.webTab(for: tab.id)?.snapshot, columns: 3)
                .frame(width: Self.cardWidth)
                .shadow(color: .black.opacity(0.4), radius: 10, y: 6)
        }
        .buttonStyle(CardPressStyle())
        .rotationEffect(.degrees(tilt))
    }
}
