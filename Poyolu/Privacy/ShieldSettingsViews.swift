import PoyoluCore
import SwiftUI
import UIKit

struct ShieldDetails: View {
    @Environment(BrowserModel.self) private var model
    private func option(_ key: WritableKeyPath<ShieldSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings.shields[keyPath: key] },
                set: { on in model.customizeShields { $0[keyPath: key] = on } })
    }

    var body: some View {
        Form {
            Section {
                Toggle("Cosmetic filtering", isOn: option(\.cosmetic))
                Toggle("Scriptlets and extended CSS", isOn: Binding(
                    get: { model.settings.pageFiltering },
                    set: { on in model.updateSettings {
                        $0.selectProtection(.custom)
                        $0.pageFiltering = on
                    }}))
                Toggle("YouTube filters", isOn: option(\.video))
            } header: {
                Text("Ads & trackers")
            } footer: {
                Text("Scriptlets include fixes for sites that detect blockers. Video filters work best with scriptlets on. Reload open pages for new scripts to take effect.")
            }
            Section {
                Toggle("Clean tracking parameters", isOn: option(\.cleanLinks))
                Toggle("Dismiss cookie banners", isOn: option(\.dismissBanners))
                Toggle("Block popups and redirects", isOn: option(\.stopPopups))
            } header: {
                Text("Website privacy")
            } footer: {
                Text("Banner dismissal rejects optional cookies where possible. Cookie filter lists can still hide notices. WebKit also restricts automatic windows.")
            }
            Section {
                Toggle("Estimate blocked requests", isOn: Binding(
                    get: { model.settings.shields.estimates },
                    set: { on in model.updateSettings { $0.shields.estimates = on } }))
            } footer: {
                Text("Samples page resources briefly after loading. Switching this off leaves filtering active and keeps existing reports.")
            }
        }
    }
}

struct ShieldPermissions: View {
    @Environment(BrowserModel.self) private var model
    private func permission(_ key: WritableKeyPath<ShieldSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.settings.shields[keyPath: key] },
                set: { on in model.updateSettings { $0.shields[keyPath: key] = on } })
    }
    var body: some View {
        Form {
            Section {
                Toggle("Disable JavaScript by default", isOn: permission(\.disableJavaScript))
            } footer: {
                Text("Some sites need JavaScript. Use the address-bar shield to override this default for a site.")
            }
            Section {
                Toggle("Block camera requests", isOn: permission(\.denyCamera))
                Toggle("Block microphone requests", isOn: permission(\.denyMicrophone))
                if #available(iOS 27.0, *) {
                    Toggle("Block location requests", isOn: permission(\.denyLocation))
                }
                Button("Open iOS permission settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } footer: {
                Text("These switches deny new requests. Otherwise iOS and WebKit manage consent. Close an active call to stop its camera or microphone.")
            }
        }
    }
}

struct ShieldExceptions: View {
    @Environment(BrowserModel.self) private var model
    let open: (SettingsPane) -> Void
    var body: some View {
        let sites = model.sitePreferences.shieldExceptions
        Form {
            Section {
                if sites.isEmpty { Text("No saved overrides").foregroundStyle(.secondary) }
                ForEach(sites, id: \.self) { site in
                    if let prefs = model.sitePreferences.sites[site] {
                        DisclosureGroup(site) {
                            Text(details(prefs)).font(.subheadline).foregroundStyle(.secondary)
                            Button("Reset protection for this site") { model.resetShieldException(site) }
                        }
                    }
                }
            } header: {
                Text("Saved site overrides")
            } footer: {
                Text("Resetting uses global rules again. Your zoom, desktop layout and manually hidden items stay unchanged.")
            }
            Section("Private browsing") {
                Button { open(.privateSignIns) } label: {
                    LabeledContent("Private sign-ins", value: model.privateSignIns.sites.count.formatted())
                }
            }
        }
    }
    private func details(_ prefs: SitePreferences) -> String {
        var items: [String] = []
        if prefs.blockingEnabled == false { items.append("Shields off") }
        if prefs.pageFilteringDisabled == true { items.append("Scripts off") }
        if prefs.bannerDismissalDisabled == true { items.append("Banner dismissal off") }
        if prefs.linkCleaningDisabled == true { items.append("Link cleaning off") }
        if let js = prefs.javaScript { items.append(js ? "JavaScript on" : "JavaScript off") }
        if prefs.denyCamera == true { items.append("Camera blocked") }
        if prefs.denyMicrophone == true { items.append("Microphone blocked") }
        if prefs.denyLocation == true { items.append("Location blocked") }
        return items.joined(separator: " · ")
    }
}

struct ShieldBrowsingData: View {
    @Environment(BrowserModel.self) private var model
    let open: (SettingsPane) -> Void
    private enum Action: String, Identifiable {
        case history = "Clear all history"
        case cache = "Clear cache"
        case storage = "Clear cookies and website data"
        var id: String { rawValue }
    }
    @State private var pending: Action?
    @State private var clearing = false
    var body: some View {
        Form {
            Section {
                Button("Automatically clear site data") { open(.profiles) }
            } footer: {
                Text("Choose sites separately for each sign-in profile.")
            }
            Section("All normal tabs") {
                Button(Action.history.rawValue, role: .destructive) { pending = .history }
            }
            Section {
                Button(Action.cache.rawValue, role: .destructive) { pending = .cache }
                Button(Action.storage.rawValue, role: .destructive) { pending = .storage }
                if clearing { ProgressView() }
            } header: {
                Text(model.profiles.label(for: model.profiles.preferredID))
            } footer: {
                Text("Clearing website data signs you out of sites in the active profile. Private sign-ins are separate.")
            }.disabled(clearing)
        }
        .confirmationDialog(pending?.rawValue ?? "Clear data", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible, presenting: pending) { action in
            Button(action.rawValue, role: .destructive) {
                if action == .history { model.clearHistory(since: nil) }
                else {
                    clearing = true
                    Task { await model.clearProfileData(cacheOnly: action == .cache); clearing = false }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}
