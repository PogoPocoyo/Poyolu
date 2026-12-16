import PoyoluCore
import SwiftUI
import UIKit
import WebKit

/// The ··· menu, as an extension of the navigation bar (as in Quiche): a
/// Liquid Glass panel that grows out of the ··· button, sitting right on
/// top of the bar at the bar's own width. The bar stays in place and its
/// ··· turns into ✕. Inside: the page, its actions as a grid of round
/// buttons, text size, and this site's own switches as chips.
struct SpotPageMenu: View {
    @Environment(BrowserModel.self) private var model
    let size: CGSize
    let insets: EdgeInsets
    /// The navigation bar's frame (both rows when it has two).
    let barFrame: CGRect
    /// Where the ··· button sits, so the panel grows out of it.
    let menuButtonX: CGFloat
    let onTop: Bool
    /// The bar's own glass tint and ink, so the menu is the same Liquid
    /// Glass as the bar it grows out of.
    var tint: Color? = nil
    var ink: Color = .white
    @State private var siteOpen = false
    @State private var eligiblePiPPage: PiPPage?
    @State private var readerPage: PiPPage?
    @State private var downloadablePage: PiPPage?
    @State private var translationPage: PiPPage?
    private static let toolsWorld = WKContentWorld.world(name: "PoyoluMenuChecks")

    private struct PiPPage: Equatable {
        let tab: ObjectIdentifier
        let url: URL?
        let revision: UInt64
    }

    private var pipPage: PiPPage? {
        guard shown, let webTab, !webTab.isLoading else { return nil }
        return PiPPage(tab: ObjectIdentifier(webTab), url: webTab.url, revision: webTab.readerNavigationRevision)
    }

    private var shown: Bool { model.isShowingPageMenu }
    private var webTab: WebTab? { model.selectedWebTab }
    private var url: URL? { webTab?.url ?? model.selectedTab?.url }
    private var site: String { AddressResolver.displayHost(for: url) }

    var body: some View {
        let room = onTop ? size.height - barFrame.maxY - insets.bottom - 20 : barFrame.minY - insets.top - 20
        ZStack(alignment: .topLeading) {
            Color.black.opacity(shown ? 0.18 : 0)
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .allowsHitTesting(shown)
                .onTapGesture(perform: close)
            ScrollView {
                content
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .frame(maxHeight: max(0, room))
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: barFrame.width)
            .glassSurface(RoundedRectangle(cornerRadius: 30, style: .continuous), tint: tint, interactive: false)
            .frame(width: size.width,
                   height: max(0, room),
                   alignment: onTop ? .top : .bottom)
            .position(x: size.width / 2,
                      y: onTop ? barFrame.maxY + 10 + room / 2 : barFrame.minY - 10 - room / 2)
            .scaleEffect(shown ? 1 : 0.2, anchor: anchor)
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
        }
        .frame(width: size.width, height: size.height)
        .animation(shown ? .spring(response: 0.42, dampingFraction: 0.8) : .spring(response: 0.3, dampingFraction: 0.95),
                   value: shown)
        .accessibilityHidden(!shown)
        .task(id: pipPage) {
            readerPage = nil
            translationPage = nil
            guard let page = pipPage, let webTab else { return }
            let article = await webTab.extractReaderArticle()
            guard !Task.isCancelled, pipPage == page else { return }
            readerPage = article == nil ? nil : page
            let foreignLanguage = await webTab.pageTranslation.isForeignLanguage(on: webTab)
            guard !Task.isCancelled, pipPage == page else { return }
            translationPage = foreignLanguage ? page : nil
        }
        .task(id: pipPage) {
            eligiblePiPPage = nil
            downloadablePage = nil
            guard let page = pipPage, let webTab else { return }
            // Check only while the menu is open, including media that
            // becomes ready after the first check. Never start playback here.
            while !Task.isCancelled {
                let result = await webTab.pictureInPicture("available")
                guard !Task.isCancelled, pipPage == page else { return }
                eligiblePiPPage = (result == "available" || result == "pip") ? page : nil
                let downloadable = await hasDownloadableVideo(webTab)
                guard !Task.isCancelled, pipPage == page else { return }
                downloadablePage = downloadable ? page : nil
                do { try await Task.sleep(for: .milliseconds(1200)) }
                catch { return }
            }
        }
    }

    private func hasDownloadableVideo(_ tab: WebTab) async -> Bool {
        guard let json = try? await tab.webView.evaluateJavaScript(PageTools.videoSources, in: nil, contentWorld: Self.toolsWorld) as? String,
              let data = json.data(using: .utf8),
              let result = try? JSONDecoder().decode(MenuVideoSources.self, from: data) else { return false }
        return result.items.contains { item in
            guard let url = URL(string: item.u) else { return false }
            return VideoSources.kind(of: url) != nil
        }
    }

    private struct MenuVideoSources: Decodable {
        struct Item: Decodable { let u: String }
        let items: [Item]
    }

    /// The ··· button's spot on screen, as a unit point.
    private var anchor: UnitPoint {
        UnitPoint(x: menuButtonX / max(size.width, 1),
                  y: (onTop ? barFrame.maxY : barFrame.minY) / max(size.height, 1))
    }

    private func close() {
        withAnimation(Spot.motion) { model.isShowingPageMenu = false }
    }

    /// Closes the menu, then does something once it's out of the way.
    private func then(_ next: @escaping () -> Void) {
        withAnimation(Spot.motion) { model.isShowingPageMenu = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: next)
    }

    /// The menu, top to bottom: the page (with bookmark), four everyday
    /// actions as tiles, this site's settings as one tidy group, places
    /// to go as a row of icons, and the tab itself at the foot.
    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            quickTiles
            siteGroup
            actionList
            placesRow
        }
        .padding(14)
        .foregroundStyle(ink)
    }

    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(spotSiteColor(url, live: webTab?.siteColor))
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(webTab?.title.isEmpty == false ? webTab!.title : (model.selectedTab?.displayTitle ?? "Start Page"))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if model.selectedMode == .normal && model.profiles.hasAdditionalProfiles {
                    Button { then { openSettings(.profiles) } } label: {
                        Label(model.profiles.label(for: model.selectedTab?.profileID), systemImage: "person.crop.circle")
                            .font(.caption).lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens Sign-in Profiles")
                }
                Text(site).font(.system(size: 12)).foregroundStyle(ink.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 4)
            // Bar buttons moved into the menu sit here, small, by the page
            // they act on, instead of crowding a row of their own.
            ForEach(movedBarKinds, id: \.self) { kind in
                roundButton(kind.symbol, label: kind.barTitle) { then { run(kind) } }
                    .disabled(kind == .back && webTab?.canGoBack != true
                              || kind == .forward && webTab?.canGoForward != true)
                    .opacity(kind == .back && webTab?.canGoBack != true
                             || kind == .forward && webTab?.canGoForward != true ? 0.4 : 1)
            }
        }
        .padding(.horizontal, 2)
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(Circle().fill(ink.opacity(0.1)))
                .contentShape(Circle())
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel(label)
    }

    // MARK: Tiles

    private var quickTiles: some View {
        HStack(spacing: 8) {
            tile("Share", symbol: "square.and.arrow.up") {
                then { withAnimation(Spot.motion) { model.isShowingShare = true } }
            }
            tile(model.isSelectedPageBookmarked ? "Bookmarked" : "Bookmark",
                 symbol: model.isSelectedPageBookmarked ? "star.fill" : "star") {
                let pinned = model.isSelectedPageBookmarked
                model.toggleBookmarkForSelectedPage()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                model.showToast(pinned ? "Bookmark removed" : "Bookmarked")
            }
            if let page = pipPage, readerPage == page {
                tile("Reader", symbol: "doc.plaintext") {
                    guard let tab = webTab else { return }
                    let revision = tab.readerNavigationRevision
                    let url = tab.webView.url
                    then {
                        guard model.selectedWebTab === tab, tab.readerNavigationRevision == revision,
                              tab.webView.url == url else { return }
                        model.showReader()
                    }
                }
            }
            tile("Find", symbol: "magnifyingglass") { then { model.findInPage() } }
        }
        .disabled(webTab == nil)
        .opacity(webTab == nil ? 0.45 : 1)
    }

    private func tile(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink.opacity(0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(SinkButtonStyle())
    }

    // MARK: This site

    private var siteGroup: some View {
        let blocking = model.settings.contentBlocking && model.sitePreferences.blockingEnabled(for: url)
        let bar = model.selectedSiteBar
        let blocked = webTab?.blockedCount ?? 0
        let tint = bar.tint ?? model.toolbar.matchesSiteColor
        let shrink = bar.shrink ?? model.settings.hideToolbarOnScroll
        return VStack(spacing: 0) {
            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) { siteOpen.toggle() }
            } label: {
                HStack(spacing: 12) {
                    rowIcon(blocking ? "shield.lefthalf.filled" : "globe")
                    Text(site.isEmpty ? "This Site" : site).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if blocking && blocked > 0 {
                        Text("\(blocked) blocked").font(.system(size: 13)).foregroundStyle(ink.opacity(0.5))
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .rotationEffect(.degrees(siteOpen ? 180 : 0))
                        .foregroundStyle(ink.opacity(0.6))
                }
                .padding(.horizontal, 12)
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(siteOpen ? "Hides this site's settings" : "Shows this site's settings")
            if siteOpen { siteControls(blocking: blocking, blocked: blocked, tint: tint, shrink: shrink) }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink.opacity(0.08)))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .disabled(url == nil)
        .opacity(url == nil ? 0.45 : 1)
    }

    @ViewBuilder private func siteControls(blocking: Bool, blocked: Int, tint: Bool, shrink: Bool) -> some View {
        Group {
            divider
            HStack(spacing: 12) {
                rowIcon("textformat.size")
                Text("Text Size").font(.system(size: 15))
                Spacer(minLength: 4)
                textSize
            }
            .padding(.horizontal, 12)
            .frame(height: 50)
            divider
            toggleRow("JavaScript", symbol: "curlybraces", on: model.isJavaScriptOnForSelectedSite) {
                model.toggleJavaScriptForSelectedSite()
            }
            divider
            toggleRow("Block Trackers",
                      symbol: "shield.lefthalf.filled", on: blocking) {
                if model.settings.contentBlocking { model.toggleBlockingForSelectedSite() }
            }
            divider
            toggleRow("Dark Page", symbol: "moon", on: model.isDarkPageOnForSelectedSite) {
                model.toggleDarkMode()
            }
            divider
            toggleRow("Desktop Site", symbol: "desktopcomputer", on: model.selectedDesktopLayout != .mobile) {
                model.toggleDesktopSite()
            }
            if model.canPinSelectedPage {
                divider
                toggleRow("Force Desktop Layout", symbol: "arrow.left.and.right", on: model.selectedDesktopLayout == .forced) {
                    model.toggleForceDesktopLayout()
                }
            }
            divider
            toggleRow("Bar Takes Site Color", symbol: "paintpalette", on: tint) {
                model.updateSelectedSiteBar { $0.tint = !tint }
            }
            divider
            toggleRow("Shrink Bar on Scroll", symbol: "arrow.down.right.and.arrow.up.left", on: shrink) {
                model.updateSelectedSiteBar { $0.shrink = !shrink }
            }
            divider
            if model.showsCanvasSiteControl {
                toggleRow("Canvas Protection", symbol: "fingerprint", on: model.selectedSiteCanvasProtected) {
                    model.toggleSelectedSiteCanvasProtection()
                }
                divider
            }
            if let webTab, let origin = SitePermissionRules.origin(of: webTab.webView.url) {
                SpotSitePermissions(tab: webTab, origin: origin)
                divider
            }
            listRow("Custom Style…", symbol: "paintbrush.pointed") { then { model.isEditingSiteStyle = true } }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var divider: some View {
        Rectangle().fill(ink.opacity(0.1)).frame(height: 0.5).padding(.leading, 48)
    }

    private func rowIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .medium))
            .frame(width: 24)
    }

    private func toggleRow(_ title: String, detail: String? = nil, symbol: String, on: Bool,
                           action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) { action() }
        } label: {
            HStack(spacing: 12) {
                rowIcon(symbol)
                Text(title).font(.system(size: 15)).lineLimit(1)
                if let detail {
                    Text(detail).font(.system(size: 13)).foregroundStyle(ink.opacity(0.5)).lineLimit(1)
                }
                Spacer(minLength: 4)
                SpotMiniSwitch(on: on, ink: ink)
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "On" : "Off")
    }

    private var textSize: some View {
        let zoom = model.selectedSitePreferences.zoom ?? 1.0
        return HStack(spacing: 0) {
            Button { model.zoom(by: -1) } label: {
                Image(systemName: "minus").font(.system(size: 12, weight: .bold)).frame(width: 34, height: 32)
            }
            .accessibilityLabel("Smaller text")
            Button { model.zoom(by: 0) } label: {
                Text("\(Int((zoom * 100).rounded()))%")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .frame(width: 46, height: 32)
                    .contentTransition(.numericText())
            }
            .accessibilityLabel("Reset text size")
            Button { model.zoom(by: 1) } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .bold)).frame(width: 34, height: 32)
            }
            .accessibilityLabel("Bigger text")
        }
        .buttonStyle(.plain)
        .background(Capsule().fill(ink.opacity(0.1)))
        .animation(Spot.motion, value: zoom)
    }

    // MARK: Places and the tab

    private struct Place: Identifiable {
        let id: String
        let symbol: String
        let run: () -> Void
    }

    /// Back, Forward and Tabs, when they were moved off the bar.
    private var movedBarKinds: [ToolbarItemKind] {
        model.toolbar.kinds(.menu).filter { ([.back, .forward, .tabs] as [ToolbarItemKind]).contains($0) }
    }

    /// Four places, as quiet icons. (Edit Bar lives in Settings.)
    private var places: [Place] {
        [
            Place(id: "History", symbol: "clock.arrow.circlepath") { then { open(.history) } },
            Place(id: "Bookmarks", symbol: "book") { then { open(.bookmarks) } },
            Place(id: "Downloads", symbol: "arrow.down.circle") { then { open(.downloads) } },
            Place(id: "Settings", symbol: "gearshape") { then { openSettings(.root) } },
        ]
    }

    private var placesRow: some View {
        HStack(spacing: 0) {
            ForEach(places) { place in
                Button(action: place.run) {
                    Image(systemName: place.symbol).font(.system(size: 17, weight: .medium))
                        .foregroundStyle(ink.opacity(0.8))
                        .frame(width: 44, height: 44)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SinkButtonStyle())
                .accessibilityLabel(place.id)
            }
        }
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink.opacity(0.08)))
    }

    /// Page-specific actions only. Tab management lives in the tab overview.
    @ViewBuilder private var actionList: some View {
        if let tab = webTab, AddressResolver.isStorableWebURL(tab.url) {
            VStack(spacing: 0) {
                listRow("Hide Distracting Items", symbol: "eye.slash") {
                    let revision = tab.readerNavigationRevision
                    then {
                        guard model.selectedWebTab === tab, tab.readerNavigationRevision == revision else { return }
                        model.setHidingItems(true)
                    }
                }
                if model.hiddenItemCountForSelectedSite > 0 {
                    divider
                    listRow("Restore All Hidden Items", symbol: "eye") {
                        let revision = tab.readerNavigationRevision
                        then {
                            guard model.selectedWebTab === tab, tab.readerNavigationRevision == revision else { return }
                            model.showHiddenItems()
                        }
                    }
                }
                if let page = pipPage, eligiblePiPPage == page {
                    divider
                    listRow("Picture in Picture", symbol: "pip.enter") { then { model.togglePictureInPicture() } }
                }
                if tab.pageTranslation.showsOriginalAction(for: tab)
                    || (pipPage != nil && translationPage == pipPage && tab.pageTranslation.canTranslate(tab)) {
                    divider
                    let showingOriginalAction = tab.pageTranslation.showsOriginalAction(for: tab)
                    listRow(showingOriginalAction ? "Show Original" : "Translate Page", symbol: "translate") {
                        let revision = tab.readerNavigationRevision
                        let url = tab.url
                        then {
                            guard model.selectedWebTab === tab, tab.readerNavigationRevision == revision, tab.url == url else { return }
                            if showingOriginalAction {
                                Task {
                                    if await tab.pageTranslation.showOriginal(on: tab), model.selectedWebTab === tab {
                                        model.showToast("Showing original")
                                    }
                                }
                            } else {
                                tab.pageTranslation.isChoosingLanguage = true
                            }
                        }
                    }
                }
                if let page = pipPage, downloadablePage == page {
                    divider
                    listRow("Download Video", symbol: "arrow.down.circle") {
                        let revision = tab.readerNavigationRevision
                        then {
                            guard model.selectedWebTab === tab, tab.readerNavigationRevision == revision else { return }
                            model.downloadVideo()
                        }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink.opacity(0.08)))
        }
    }

    private func listRow(_ title: String, symbol: String, destructive: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                rowIcon(symbol)
                Text(title).font(.system(size: 15)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(destructive ? Color(red: 0.95, green: 0.3, blue: 0.27) : ink)
            .padding(.horizontal, 12)
            .frame(height: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func run(_ kind: ToolbarItemKind) {
        switch kind {
        case .back: model.goBack()
        case .forward: model.goForward()
        case .tabs: model.showTabOverview()
        default: model.perform(kind)
        }
    }

    private func open(_ section: LibrarySection) {
        withAnimation(Spot.motion) { model.showLibrary(section) }
    }

    private func openSettings(_ pane: SettingsPane) {
        model.settingsStart = pane
        withAnimation(Spot.motion) { model.isShowingSettings = true }
    }
}

/// The share sheet, as in the mockup: the page, a row of places to send
/// it, and actions. "More" opens the system share sheet for every app.
struct SpotShareSheet: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.openURL) private var openURL
    let size: CGSize

    private var shown: Bool { model.isShowingShare }
    private var url: URL? { (model.selectedWebTab?.url ?? model.selectedTab?.url).map(model.shareable) }
    private var title: String { model.selectedTab?.displayTitle ?? "" }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(shown ? 0.35 : 0)
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(shown)
                .onTapGesture(perform: close)
            sheet
                .frame(width: size.width - 16)
                .spotDarkGlass(RoundedRectangle(cornerRadius: 34, style: .continuous))
                .padding(.bottom, 8)
                .offset(y: shown ? 0 : 600)
                .allowsHitTesting(shown)
        }
        .frame(width: size.width, height: size.height, alignment: .bottom)
        .animation(Spot.motion, value: shown)
        .accessibilityHidden(!shown)
    }

    private func close() {
        withAnimation(Spot.motion) { model.isShowingShare = false }
    }

    private func done(_ message: String? = nil) {
        close()
        if let message { model.showToast(message) }
    }

    private var sheet: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(spotSiteColor(url, live: model.selectedWebTab?.siteColor))
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                    Text(AddressResolver.displayHost(for: url)).font(.system(size: 13)).foregroundStyle(Spot.secondary)
                }
                Spacer(minLength: 0)
                SpotCircleButton(symbol: "xmark", label: "Close share sheet", iconSize: 14, weight: .bold, action: close)
            }
            .padding(16)
            if let url {
                HStack(spacing: 6) {
                    target("Message", symbol: "message.fill", color: Color(red: 0.2, green: 0.78, blue: 0.35)) {
                        if let link = URL(string: "sms:&body=" + (url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) {
                            openURL(link)
                        }
                        done()
                    }
                    target("Mail", symbol: "envelope.fill", color: Color(red: 0.04, green: 0.52, blue: 1)) {
                        var parts = URLComponents()
                        parts.scheme = "mailto"
                        parts.queryItems = [URLQueryItem(name: "subject", value: title), URLQueryItem(name: "body", value: url.absoluteString)]
                        if let link = parts.url { openURL(link) }
                        done()
                    }
                    target("Safari", symbol: "safari.fill", color: Color(red: 0.2, green: 0.47, blue: 0.96)) {
                        model.openInSafari(url)
                        done()
                    }
                    ShareLink(item: url) {
                        targetFace("More", symbol: "ellipsis", color: Color.white.opacity(0.18))
                    }
                    .buttonStyle(.plain)
                    .simultaneousGesture(TapGesture().onEnded { close() })
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 12)
                SpotGroup {
                    action("Copy link", symbol: "doc.on.doc") {
                        model.copySelectedLink()
                        close()
                    }
                    action(model.isSelectedPageBookmarked ? "Remove bookmark" : "Add bookmark",
                           symbol: model.isSelectedPageBookmarked ? "star.fill" : "star") {
                        let pinned = model.isSelectedPageBookmarked
                        model.toggleBookmarkForSelectedPage()
                        done(pinned ? "Bookmark removed" : "Bookmarked")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(.white)
    }

    private func target(_ title: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { targetFace(title, symbol: symbol, color: color) }
            .buttonStyle(.plain)
    }

    private func targetFace(_ title: String, symbol: String, color: Color) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(color))
            Text(title).font(.system(size: 12, weight: .medium))
        }
        .frame(maxWidth: .infinity)
    }

    private func action(_ title: String, symbol: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack {
                Text(title).font(.system(size: 16))
                Spacer()
                Image(systemName: symbol).font(.system(size: 16, weight: .medium))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A small switch drawn in the menu's ink, so it reads on light glass and
/// dark glass alike.
struct SpotMiniSwitch: View {
    let on: Bool
    let ink: Color

    var body: some View {
        Capsule()
            .fill(on ? Spot.switchOn : ink.opacity(0.16))
            .frame(width: 40, height: 24)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(.white)
                    .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                    .padding(2)
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.75), value: on)
    }
}
