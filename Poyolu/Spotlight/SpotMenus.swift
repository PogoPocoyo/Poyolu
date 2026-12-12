import PoyoluCore
import PoyoluSync
import SwiftUI
import UIKit

/// The ··· menu, as in the mockup: a dark glass sheet rising from the
/// bottom with the page, Reader / Find / Share / Reload, text size, this
/// site's own settings, and the rest of the browser.
struct SpotPageMenu: View {
    @Environment(BrowserModel.self) private var model
    let size: CGSize
    let insets: EdgeInsets

    private var shown: Bool { model.isShowingPageMenu }
    private var webTab: WebTab? { model.selectedWebTab }
    private var url: URL? { webTab?.url ?? model.selectedTab?.url }
    private var site: String { AddressResolver.displayHost(for: url) }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(shown ? 0.35 : 0)
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(shown)
                .onTapGesture(perform: close)
            ScrollView {
                content
            }
            .scrollIndicators(.hidden)
            .frame(maxHeight: min(640, size.height - insets.top - 20))
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: size.width - 16)
            .spotDarkGlass(RoundedRectangle(cornerRadius: 34, style: .continuous))
            .padding(.bottom, 8)
            .offset(y: shown ? 0 : 760)
            .allowsHitTesting(shown)
        }
        .frame(width: size.width, height: size.height, alignment: .bottom)
        .animation(Spot.motion, value: shown)
        .accessibilityHidden(!shown)
    }

    private func close() {
        withAnimation(Spot.motion) { model.isShowingPageMenu = false }
    }

    /// Closes the menu, then does something once it's out of the way.
    private func then(_ next: @escaping () -> Void) {
        withAnimation(Spot.motion) { model.isShowingPageMenu = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: next)
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            tiles
            VStack(spacing: 0) {
                SpotGroup {
                    textSizeRow
                    ForEach(menuKinds) { kind in
                        menuButton(kind.barTitle, symbol: kind.symbol) { then { run(kind) } }
                    }
                }
                SpotLabel(site.isEmpty ? "This site" : site, top: 14)
                SpotGroup {
                    siteRows
                }
                Color.clear.frame(height: 10)
                SpotGroup {
                    menuButton("History", symbol: "clock.arrow.circlepath") { then { open(.history) } }
                    menuButton("Bookmarks", symbol: "bookmark") { then { open(.bookmarks) } }
                    menuButton("Downloads", symbol: "arrow.down.to.line") { then { open(.downloads) } }
                    menuButton("New tab", symbol: "plus") { then { model.newTab(mode: model.selectedMode, focus: false) } }
                    menuButton("New private tab", symbol: "lock") { then { model.newTab(mode: .private, focus: false) } }
                    menuButton("Close this tab", symbol: "xmark") { then { model.closeSelectedTab() } }
                    menuButton("Customize navigation bar", symbol: "rectangle.bottomhalf.inset.filled") {
                        then { openSettings(.toolbar) }
                    }
                    menuButton("Settings", symbol: "gearshape") { then { openSettings(.root) } }
                }
                Color.clear.frame(height: 14)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
        }
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(spotSiteColor(url, live: webTab?.siteColor))
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(webTab?.title.isEmpty == false ? webTab!.title : (model.selectedTab?.displayTitle ?? ""))
                    .font(.system(size: 16, weight: .bold))
                    .lineLimit(1)
                Text(site).font(.system(size: 13)).foregroundStyle(Spot.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            SpotCircleButton(symbol: model.isSelectedPagePinned ? "star.fill" : "star",
                             label: model.isSelectedPagePinned ? "Remove bookmark" : "Add bookmark") {
                let pinned = model.isSelectedPagePinned
                model.togglePinForSelectedPage()
                model.showToast(pinned ? "Bookmark removed" : "Bookmarked")
            }
            SpotCircleButton(symbol: "xmark", label: "Close menu", iconSize: 14, weight: .bold, action: close)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var tiles: some View {
        let reader = model.readerArticle != nil
        return HStack(spacing: 8) {
            tile("Reader", symbol: "doc.plaintext", on: reader) { then { model.showReader() } }
            tile("Find", symbol: "magnifyingglass", on: false) { then { model.findInPage() } }
            tile("Share", symbol: "square.and.arrow.up", on: false) {
                then { withAnimation(Spot.motion) { model.isShowingShare = true } }
            }
            tile("Reload", symbol: "arrow.clockwise", on: false) { then { model.reloadOrStop() } }
        }
        .padding(.horizontal, 12)
    }

    private func tile(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 74)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(on ? Spot.accent.opacity(0.32) : Color.white.opacity(0.1)))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(SinkButtonStyle())
        .disabled(webTab == nil)
    }

    private var textSizeRow: some View {
        let zoom = model.selectedSitePreferences.zoom ?? 1.0
        return SpotRow(title: "Text size") {
            Button { model.zoom(by: -1) } label: {
                Text("A").font(.system(size: 13, weight: .bold)).frame(width: 40, height: 34)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Smaller text")
            Button { model.zoom(by: 0) } label: {
                Text("\(Int((zoom * 100).rounded()))%")
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .frame(width: 48)
                    .contentTransition(.numericText())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reset text size")
            Button { model.zoom(by: 1) } label: {
                Text("A").font(.system(size: 19, weight: .bold)).frame(width: 40, height: 34)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Bigger text")
        }
        .animation(Spot.motion, value: zoom)
    }

    /// The bar's buttons placed in the menu.
    private var menuKinds: [ToolbarItemKind] {
        model.toolbar.kinds(.menu).filter { ToolbarItemKind.barChoices.contains($0) }
    }

    private func run(_ kind: ToolbarItemKind) {
        switch kind {
        case .back: model.goBack()
        case .forward: model.goForward()
        case .tabs: model.showTabOverview()
        case .share: withAnimation(Spot.motion) { model.isShowingShare = true }
        case .reload: model.reloadOrStop()
        default: model.perform(kind)
        }
    }

    @ViewBuilder private var siteRows: some View {
        let blocking = model.settings.contentBlocking && model.sitePreferences.blockingEnabled(for: url)
        let bar = model.selectedSiteBar
        let tinted = bar.tint ?? model.toolbar.matchesSiteColor
        let shrinks = bar.shrink ?? model.settings.hideToolbarOnScroll
        let blocked = webTab?.blockedCount ?? 0
        SpotToggleRow(title: "JavaScript",
                      subtitle: model.isJavaScriptOnForSelectedSite ? "Allowed on this site" : "Blocked on this site",
                      isOn: model.isJavaScriptOnForSelectedSite) { _ in model.toggleJavaScriptForSelectedSite() }
        SpotToggleRow(title: "Content blocking",
                      subtitle: blocking ? "\(blocked) trackers and ads blocked" : "Off for this site",
                      isOn: blocking) { _ in
            if model.settings.contentBlocking { model.toggleBlockingForSelectedSite() }
        }
        SpotToggleRow(title: "Desktop website", subtitle: "Ask for the full site",
                      isOn: model.selectedSitePreferences.desktopSite ?? false) { _ in model.toggleDesktopSite() }
        SpotToggleRow(title: "Bar matches site color", subtitle: "Just for \(site.isEmpty ? "this site" : site)",
                      isOn: tinted) { on in model.updateSelectedSiteBar { $0.tint = on } }
        SpotToggleRow(title: "Bar shrinks while scrolling", subtitle: "Just for \(site.isEmpty ? "this site" : site)",
                      isOn: shrinks) { on in model.updateSelectedSiteBar { $0.shrink = on } }
    }

    private func menuButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 22)
                Text(title).font(.system(size: 16))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
    @Environment(SyncModel.self) private var sync
    @Environment(\.openURL) private var openURL
    let size: CGSize

    private var shown: Bool { model.isShowingShare }
    private var url: URL? { model.selectedWebTab?.url ?? model.selectedTab?.url }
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
                    action(model.isSelectedPagePinned ? "Remove bookmark" : "Add bookmark",
                           symbol: model.isSelectedPagePinned ? "star.fill" : "star") {
                        let pinned = model.isSelectedPagePinned
                        model.togglePinForSelectedPage()
                        done(pinned ? "Bookmark removed" : "Bookmarked")
                    }
                    if model.selectedMode == .normal {
                        ForEach(sync.sendTargets) { device in
                            action("Send to \(device.name)", symbol: "paperplane") {
                                let isPrivate = model.selectedMode == .private
                                close()
                                Task {
                                    let message = await sync.send(url: url, title: title, isPrivate: isPrivate, to: device)
                                    model.showToast(message)
                                }
                            }
                        }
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
