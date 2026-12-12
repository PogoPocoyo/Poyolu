import PoyoluCore
import PoyoluSync
import SwiftUI
import UIKit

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

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            actionGrid
            siteChips
        }
        .padding(16)
        .foregroundStyle(ink)
    }

    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(spotSiteColor(url, live: webTab?.siteColor))
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 0) {
                Text(webTab?.title.isEmpty == false ? webTab!.title : (model.selectedTab?.displayTitle ?? ""))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(site).font(.system(size: 12)).foregroundStyle(ink.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 4)
            textSize
            roundButton(model.isSelectedPagePinned ? "star.fill" : "star",
                  label: model.isSelectedPagePinned ? "Remove bookmark" : "Add bookmark") {
                let pinned = model.isSelectedPagePinned
                model.togglePinForSelectedPage()
                model.showToast(pinned ? "Bookmark removed" : "Bookmarked")
            }
        }
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 36, height: 36)
                .background(Circle().fill(ink.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel(label)
    }

    private var textSize: some View {
        let zoom = model.selectedSitePreferences.zoom ?? 1.0
        return HStack(spacing: 0) {
            Button { model.zoom(by: -1) } label: {
                Text("A").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 36)
            }
            .accessibilityLabel("Smaller text")
            Button { model.zoom(by: 0) } label: {
                Text("\(Int((zoom * 100).rounded()))%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .frame(width: 38, height: 36)
                    .contentTransition(.numericText())
            }
            .accessibilityLabel("Reset text size")
            Button { model.zoom(by: 1) } label: {
                Text("A").font(.system(size: 17, weight: .bold)).frame(width: 30, height: 36)
            }
            .accessibilityLabel("Bigger text")
        }
        .buttonStyle(.plain)
        .background(Capsule().fill(ink.opacity(0.12)))
        .animation(Spot.motion, value: zoom)
    }

    private struct Action: Identifiable {
        let id: String
        let symbol: String
        let on: Bool
        let run: () -> Void
    }

    private var actions: [Action] {
        var list: [Action] = []
        // Bar buttons the person moved into the menu come first.
        for kind in model.toolbar.kinds(.menu) where ([.back, .forward, .tabs] as [ToolbarItemKind]).contains(kind) {
            list.append(Action(id: kind.barTitle, symbol: kind.symbol, on: false) { then { run(kind) } })
        }
        list += [
            Action(id: "Reader", symbol: "doc.plaintext", on: model.readerArticle != nil) { then { model.showReader() } },
            Action(id: "Find", symbol: "magnifyingglass", on: false) { then { model.findInPage() } },
            Action(id: "Share", symbol: "square.and.arrow.up", on: false) {
                then { withAnimation(Spot.motion) { model.isShowingShare = true } }
            },
            Action(id: "Reload", symbol: "arrow.clockwise", on: false) { then { model.reloadOrStop() } },
            Action(id: "New tab", symbol: "plus", on: false) {
                then { model.newTab(mode: model.selectedMode, focus: false) }
            },
            Action(id: "Private", symbol: "eyeglasses", on: false) { then { model.newTab(mode: .private, focus: false) } },
            Action(id: "History", symbol: "clock.arrow.circlepath", on: false) { then { open(.history) } },
            Action(id: "Bookmarks", symbol: "bookmark", on: false) { then { open(.bookmarks) } },
            Action(id: "Downloads", symbol: "arrow.down.circle", on: false) { then { open(.downloads) } },
            Action(id: "Edit bar", symbol: "slider.horizontal.3", on: false) { then { openSettings(.toolbar) } },
            Action(id: "Settings", symbol: "gearshape", on: false) { then { openSettings(.root) } },
            Action(id: "Close tab", symbol: "xmark", on: false) { then { model.closeSelectedTab() } },
        ]
        return list
    }

    private var actionGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 12) {
            ForEach(actions) { action in
                Button(action: action.run) {
                    VStack(spacing: 6) {
                        Image(systemName: action.symbol)
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 50, height: 50)
                            .background(Circle().fill(action.on ? Spot.accent.opacity(0.35) : ink.opacity(0.12)))
                        Text(action.id)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(SinkButtonStyle())
                .disabled(webTab == nil && ["Reader", "Find", "Share", "Reload"].contains(action.id))
            }
        }
    }

    private var siteChips: some View {
        let blocking = model.settings.contentBlocking && model.sitePreferences.blockingEnabled(for: url)
        let bar = model.selectedSiteBar
        let blocked = webTab?.blockedCount ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            Text(site.isEmpty ? "This site" : site)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ink.opacity(0.55))
                .padding(.leading, 4)
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    chip("JavaScript", symbol: "curlybraces", on: model.isJavaScriptOnForSelectedSite) {
                        model.toggleJavaScriptForSelectedSite()
                    }
                    chip(blocking ? "Blocking \(blocked)" : "Blocking", symbol: "shield.lefthalf.filled", on: blocking) {
                        if model.settings.contentBlocking { model.toggleBlockingForSelectedSite() }
                    }
                    chip("Desktop", symbol: "desktopcomputer", on: model.selectedSitePreferences.desktopSite ?? false) {
                        model.toggleDesktopSite()
                    }
                    chip("Site color", symbol: "paintpalette", on: bar.tint ?? model.toolbar.matchesSiteColor) {
                        let on = bar.tint ?? model.toolbar.matchesSiteColor
                        model.updateSelectedSiteBar { $0.tint = !on }
                    }
                    chip("Shrink bar", symbol: "arrow.down.right.and.arrow.up.left",
                         on: bar.shrink ?? model.settings.hideToolbarOnScroll) {
                        let on = bar.shrink ?? model.settings.hideToolbarOnScroll
                        model.updateSelectedSiteBar { $0.shrink = !on }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        .disabled(url == nil)
    }

    private func chip(_ title: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) { action() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(on ? ink.opacity(0.24) : Color.clear))
            .overlay(Capsule().strokeBorder(ink.opacity(on ? 0 : 0.25), lineWidth: 1))
            .foregroundStyle(on ? ink : ink.opacity(0.6))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityValue(on ? "On" : "Off")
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
