import Foundation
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
    private var simpleMotion: Bool { reduced || saving }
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
    @Environment(\.scenePhase) private var phase
    @State private var siteOpen = false
    @State private var showingGameClaim = false
    @State private var eligiblePiPPage: PiPPage?
    @State private var readerPage: PiPPage?
    @State private var downloadablePage: PiPPage?
    @State private var nativeVideoPage: PiPPage?
    @State private var translationPage: PiPPage?
    private static let toolsWorld = WKContentWorld.world(name: "PoyoluMenuChecks")

    private struct PiPPage: Equatable {
        let tab: ObjectIdentifier
        let url: URL?
        let revision: UInt64
    }

    private var pipPage: PiPPage? {
        guard shown, phase == .active, let webTab, !webTab.isLoading else { return nil }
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
            if shown {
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
                .transition(simpleMotion ? .opacity : .scale(scale: 0.92, anchor: anchor).combined(with: .opacity))
            }
        }
        .frame(width: size.width, height: size.height)
        .animation(simpleMotion ? PoyoluMotion.fade : (shown ? PoyoluMotion.present : PoyoluMotion.dismiss),
                   value: shown)
        .accessibilityHidden(!shown)
        .sheet(isPresented: $showingGameClaim) {
            GameClaimPanel { destination in
                showingGameClaim = false
                guard model.selectedMode == .normal else { return }
                model.load(destination)
            }
        }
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
            nativeVideoPage = nil
            guard let page = pipPage, let webTab else { return }
            // Check only while the menu is open, including media that
            // becomes ready after the first check. Never start playback here.
            var interval = 1200
            while !Task.isCancelled {
                let result = await webTab.pictureInPicture("available")
                guard !Task.isCancelled, pipPage == page else { return }
                let eligible = (result == "available" || result == "pip") ? page : nil
                if eligiblePiPPage != eligible { eligiblePiPPage = eligible }
                let downloadable = await hasDownloadableVideo(webTab)
                guard !Task.isCancelled, pipPage == page else { return }
                let next = downloadable ? page : nil
                if downloadablePage != next { downloadablePage = next }
                let native = await NativeVideoOffer.detect(in: webTab)
                guard !Task.isCancelled, pipPage == page else { return }
                let nativePage = native == nil ? nil : page
                if nativeVideoPage != nativePage { nativeVideoPage = nativePage }

                // Back off while the same menu sits open. Either closing it
                // or putting the app in the background cancels this task.
                do { try await Task.sleep(for: .milliseconds(saving ? 6000 : interval)) }
                catch { return }
                interval = min(interval * 2, 6000)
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
            listRow("Command bar", symbol: "command") {
                then { model.startWithCommands = true; model.focusAddressBar() }
            }
            listRow("Smart paste & redirects", symbol: "doc.on.clipboard") {
                then { model.browserTool = .paste }
            }
            if model.selectedMode == .normal {
                listRow("Session snapshots", symbol: "square.stack.3d.up") {
                    then { model.browserTool = .sessions }
                }
            }
            if model.selectedMode == .normal {
                listRow("Game Claim", symbol: "gift") { then { showingGameClaim = true } }
            }
        }
        .padding(14)
        .foregroundStyle(ink)
    }

    private var header: some View {
        HStack(spacing: 10) {
            SiteIcon(url: url, size: 34, privateTabID: model.selectedMode == .private ? model.tabs.selectedID : nil)
            VStack(alignment: .leading, spacing: 1) {
                Text(webTab?.title.isEmpty == false ? webTab!.title : (model.selectedTab?.displayTitle ?? "Start Page"))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                if model.selectedMode == .normal {
                    ProfileDropdown(style: .compact)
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
                .frame(width: PoyoluSpacing.touch, height: PoyoluSpacing.touch)
                .contentShape(Rectangle())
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
        let blocking = model.settings.contentBlocking && model.selectedProtection.blockingEnabled != false
        let bar = model.selectedSiteBar
        let blocked = webTab?.blockedCount ?? 0
        let tint = bar.tint ?? model.toolbar.matchesSiteColor
        let shrink = bar.shrink ?? model.settings.hideToolbarOnScroll
        return VStack(spacing: 0) {
            Button {
                withAnimation(simpleMotion ? nil : PoyoluMotion.resize) { siteOpen.toggle() }
            } label: {
                HStack(spacing: 12) {
                    rowIcon(ShieldStatus(model).symbol)
                    Text(site.isEmpty ? "This Site" : site).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if blocking && blocked > 0 {
                        Text("≈\(blocked) blocked").font(.system(size: 13)).foregroundStyle(ink.opacity(0.5))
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
            if siteOpen { siteControls(tint: tint, shrink: shrink) }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ink.opacity(0.08)))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .disabled(url == nil)
        .opacity(url == nil ? 0.45 : 1)
    }

    @ViewBuilder private func siteControls(tint: Bool, shrink: Bool) -> some View {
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
            listRow("Custom Style…", symbol: "paintbrush.pointed") { then { model.isEditingSiteStyle = true } }
        }
        .transition(simpleMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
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
            .frame(minHeight: PoyoluSpacing.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "On" : "Off")
    }

    private var textSize: some View {
        let zoom = model.selectedSitePreferences.zoom ?? 1.0
        return HStack(spacing: 0) {
            Button { model.zoom(by: -1) } label: {
                Image(systemName: "minus").font(.system(size: 12, weight: .bold)).frame(width: PoyoluSpacing.touch, height: PoyoluSpacing.touch)
            }
            .accessibilityLabel("Smaller text")
            Button { model.zoom(by: 0) } label: {
                Text("\(Int((zoom * 100).rounded()))%")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .frame(width: 46, height: PoyoluSpacing.touch)
                    .contentTransition(.numericText())
            }
            .accessibilityLabel("Reset text size")
            Button { model.zoom(by: 1) } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .bold)).frame(width: PoyoluSpacing.touch, height: PoyoluSpacing.touch)
            }
            .accessibilityLabel("Bigger text")
        }
        .buttonStyle(.plain)
        .background(Capsule().fill(ink.opacity(0.1)))
        .animation(simpleMotion ? nil : PoyoluMotion.rearrange, value: zoom)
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
                if let page = pipPage, nativeVideoPage == page {
                    divider
                    listRow("Open in Poyolu Player", symbol: "play.rectangle") {
                        let revision = tab.readerNavigationRevision
                        then {
                            Task {
                                guard model.selectedWebTab === tab,
                                      tab.readerNavigationRevision == revision,
                                      let offer = await NativeVideoOffer.detect(in: tab),
                                      offer.isCurrent(in: model) else { return }
                                model.nativeVideo = offer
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
            .frame(minHeight: PoyoluSpacing.rowHeight)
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
    private var simpleMotion: Bool { reduced || saving }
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
            if shown {
                sheet
                    .frame(width: size.width - 16)
                    .spotDarkGlass(PoyoluSurfaces.panel)
                    .padding(.bottom, 8)
                    .transition(simpleMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .bottom)
        .animation(simpleMotion ? PoyoluMotion.fade : (shown ? PoyoluMotion.present : PoyoluMotion.dismiss), value: shown)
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
                SiteIcon(url: url, size: 44, privateTabID: model.selectedMode == .private ? model.tabs.selectedID : nil)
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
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
            .animation(reduced || saving ? nil : PoyoluMotion.resize, value: on)
    }
}

// The public offers feed is fetched on demand, independently of web tabs.
// Never read account cookies, sign users in, or submit checkout from here.
private enum EpicGiveaways {
    static let store = URL(string: "https://store.epicgames.com/free-games")!

    struct Offer: Identifiable {
        let id: String
        let title: String
        let ends: Date
        let url: URL
    }

    private struct Feed: Decodable {
        struct Payload: Decodable {
            struct CatalogPayload: Decodable {
                struct Search: Decodable { let elements: [Entry] }
                let searchStore: Search
            }
            let catalog: CatalogPayload
            enum CodingKeys: String, CodingKey { case catalog = "Catalog" }
        }
        let data: Payload
    }

    private struct Entry: Decodable {
        struct Price: Decodable {
            struct Total: Decodable { let discountPrice: Int? }
            let totalPrice: Total?
        }
        struct Promos: Decodable {
            struct Group: Decodable {
                struct Promotion: Decodable {
                    struct Discount: Decodable { let discountType: String?; let discountPercentage: Int? }
                    let startDate: String
                    let endDate: String
                    let discountSetting: Discount?
                }
                let promotionalOffers: [Promotion]
            }
            let promotionalOffers: [Group]
        }
        struct Mapping: Decodable { let pageSlug: String?; let pageType: String? }
        struct Namespace: Decodable { let mappings: [Mapping]? }
        let id: String
        let title: String
        let price: Price?
        let promotions: Promos?
        let catalogNs: Namespace?
        let offerMappings: [Mapping]?
        let productSlug: String?
        let urlSlug: String?
    }

    static func fetch() async throws -> [Offer] {
        // Use the device region, not a region override or an account API.
        let country = Locale.current.region?.identifier ?? "US"
        var target = URLComponents(string: "https://store-site-backend-static-ipv4.ak.epicgames.com/freeGamesPromotions")!
        target.queryItems = [URLQueryItem(name: "locale", value: "en-US"),
                             URLQueryItem(name: "country", value: country),
                             URLQueryItem(name: "allowCountries", value: country)]
        guard let url = target.url else { throw URLError(.badURL) }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 18
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw URLError(.badServerResponse)
        }
        return try currentOffers(from: data, now: Date())
    }

    static func currentOffers(from data: Data, now: Date) throws -> [Offer] {
        let feed = try JSONDecoder().decode(Feed.self, from: data)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let wholeSeconds = ISO8601DateFormatter()
        func date(_ string: String) -> Date? { iso.date(from: string) ?? wholeSeconds.date(from: string) }
        var results: [String: Offer] = [:]
        for entry in feed.data.catalog.searchStore.elements {
            guard entry.price?.totalPrice?.discountPrice == 0,
                  let groups = entry.promotions?.promotionalOffers else { continue }
            let ends = groups.flatMap(\.promotionalOffers).compactMap { rule -> Date? in
                guard rule.discountSetting?.discountType == "PERCENTAGE",
                      rule.discountSetting?.discountPercentage == 0,
                      let start = date(rule.startDate), let end = date(rule.endDate),
                      start <= now, now < end else { return nil }
                return end
            }.min()
            guard let ends else { continue }
            let mappings = (entry.catalogNs?.mappings ?? []) + (entry.offerMappings ?? [])
            var product: URL?
            for mapping in mappings {
                if let url = productURL(slug: mapping.pageSlug, isBundle: mapping.pageType == "bundle") {
                    product = url
                    break
                }
            }
            if product == nil { product = productURL(slug: entry.productSlug) ?? productURL(slug: entry.urlSlug) }
            let url = product ?? store
            results[entry.id] = Offer(id: entry.id, title: entry.title, ends: ends, url: url)
        }
        return results.values.sorted { $0.ends == $1.ends ? $0.id < $1.id : $0.ends < $1.ends }
    }

    private static func productURL(slug: String?, isBundle: Bool = false) -> URL? {
        guard let slug, !slug.isEmpty, slug.utf8.count <= 200,
              slug.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else {
            return nil
        }
        return URL(string: "https://store.epicgames.com/" + (isBundle ? "bundle/" : "p/") + slug)
    }
}

private struct GameClaimPanel: View {
    @Environment(\.dismiss) private var dismiss
    @State private var offers: [EpicGiveaways.Offer]?
    @State private var failed = false
    @State private var request = 0
    let open: (URL) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let offers {
                        if offers.isEmpty {
                            Label("No active Epic giveaways found", systemImage: "gift")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(offers) { offer in
                            Button { open(offer.url) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(offer.title).font(.headline)
                                        Text("Ends \(offer.ends.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.right").font(.footnote)
                                }
                            }
                            .accessibilityHint("Opens the offer on Epic Games")
                        }
                    } else if failed {
                        Label("Couldn’t load Epic’s offers", systemImage: "wifi.exclamationmark")
                        Button("Try Again") { request += 1 }
                    } else {
                        ProgressView("Checking Epic Games…")
                    }
                } header: {
                    Text("Free now on Epic Games")
                } footer: {
                    Text("Finish claiming on Epic. Check the price before you confirm.")
                }
                Button { open(EpicGiveaways.store) } label: {
                    Label("Open Epic’s Free Games page", systemImage: "arrow.up.right")
                }
            }
            .navigationTitle("Game Claim")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { request += 1 } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                }
            }
            .task(id: request) {
                offers = nil
                failed = false
                do {
                    let loaded = try await EpicGiveaways.fetch()
                    guard !Task.isCancelled else { return }
                    offers = loaded
                } catch {
                    guard !Task.isCancelled else { return }
                    failed = true
                }
            }
        }
    }
}
