import PoyoluCore
import PoyoluSync
import SwiftUI

/// Everything in the ⋯ menu. Items only appear when they can act on the
/// current page, so there are no dead buttons.
struct PageMenuContent: View {
    @Environment(BrowserModel.self) private var model
    @Environment(SyncModel.self) private var sync

    var body: some View {
        let hasPage = model.canPinSelectedPage
        let prefs = model.selectedSitePreferences
        let url = model.selectedTab?.url

        if hasPage, let url {
            Section {
                ControlGroup {
                    Button { model.zoom(by: -1) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
                    Button { model.zoom(by: 0) } label: {
                        Text("\(Int(((prefs.zoom ?? 1.0) * 100).rounded()))%")
                    }
                    Button { model.zoom(by: 1) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
                }
                .controlGroupStyle(.compactMenu)

                Button { model.findInPage() } label: { Label("Find in Page", systemImage: "doc.text.magnifyingglass") }
                Button { model.showReader() } label: { Label("Reader", systemImage: "doc.plaintext") }
                Toggle(isOn: Binding(get: { prefs.darkMode ?? false }, set: { _ in model.toggleDarkMode() })) {
                    Label("Website Dark Mode", systemImage: "moon")
                }
                Toggle(isOn: Binding(get: { prefs.desktopSite ?? false }, set: { _ in model.toggleDesktopSite() })) {
                    Label("Request Desktop Site", systemImage: "desktopcomputer")
                }
            }

            Section {
                Button { model.togglePinForSelectedPage() } label: {
                    if model.isSelectedPagePinned {
                        Label("Remove from Essentials", systemImage: "pin.slash")
                    } else {
                        Label("Pin to Essentials", systemImage: "pin")
                    }
                }
                Button { model.copySelectedLink() } label: { Label("Copy Link", systemImage: "link") }
                ShareLink(item: url) { Label("Share…", systemImage: "square.and.arrow.up") }
                // Only normal tabs can be sent; Private tabs never leave the device.
                if model.selectedMode == .normal, !sync.sendTargets.isEmpty {
                    Menu {
                        ForEach(sync.sendTargets) { device in
                            Button(device.name) { send(url, to: device) }
                        }
                    } label: {
                        Label("Send to Device", systemImage: "laptopcomputer.and.iphone")
                    }
                }
                Menu {
                    ForEach(ExternalBrowser.installed(for: url)) { browser in
                        Button(browser.name) { model.openInOtherBrowser(browser) }
                    }
                } label: {
                    Label("Open in Another Browser", systemImage: "safari")
                }
            }

            Section {
                if model.settings.contentBlocking {
                    let enabled = model.sitePreferences.blockingEnabled(for: url)
                    Toggle(isOn: Binding(get: { enabled }, set: { _ in model.toggleBlockingForSelectedSite() })) {
                        Label(blockingTitle(enabled: enabled), systemImage: enabled ? "shield.lefthalf.filled" : "shield.slash")
                    }
                }
                if model.canStaySignedInOnSelectedSite, let site = model.selectedSite {
                    Toggle(isOn: Binding(get: { model.isSelectedSiteSignInException },
                                         set: { _ in model.toggleStaySignedInForSelectedSite() })) {
                        Label("Stay Signed In on \(site)", systemImage: "person.badge.key")
                    }
                }
                if model.selectedMode == .normal, let site = model.selectedSite {
                    Button(role: .destructive) {
                        Task { await model.forgetSite(site) }
                    } label: {
                        Label("Forget \(site)", systemImage: "trash")
                    }
                }
            }
        }

        Section {
            Button { model.newTab(mode: .normal) } label: { Label("New Tab", systemImage: "plus.square.on.square") }
            Button { model.newTab(mode: .private) } label: { Label("New Private Tab", systemImage: "eyeglasses") }
        }
        Section {
            if sync.isSignedIn {
                Button { model.isShowingSyncedTabs = true } label: { Label("Desktop Tabs", systemImage: "laptopcomputer") }
            }
            Button { model.isShowingHistory = true } label: { Label("History", systemImage: "clock") }
            Button { model.isShowingDownloads = true } label: { Label("Downloads", systemImage: "arrow.down.circle") }
            Button { model.isShowingSettings = true } label: { Label("Settings", systemImage: "gearshape") }
        }
    }

    private func send(_ url: URL, to device: FxAClient.Device) {
        let title = model.selectedTab?.title ?? ""
        let isPrivate = model.selectedMode == .private
        Task {
            let message = await sync.send(url: url, title: title, isPrivate: isPrivate, to: device)
            model.showToast(message)
        }
    }

    private func blockingTitle(enabled: Bool) -> String {
        guard enabled else { return "Blocking Off for This Site" }
        let count = model.selectedWebTab?.blockedCount ?? 0
        return count > 0 ? "Blocking On · about \(count) blocked" : "Blocking On"
    }
}
