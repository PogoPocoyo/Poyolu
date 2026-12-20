import PoyoluCore
import SwiftUI

struct ProtectionDashboard: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                protection
                statistics
                access
                Section {
                    Button {
                        dismiss()
                        model.setHidingItems(true)
                    } label: { Label("Hide distracting items", systemImage: "eye.slash") }
                    if model.hiddenItemCountForSelectedSite > 0 {
                        Button("Undo last hidden item") { model.restoreLastHiddenItem() }
                        Button("Restore all hidden items") { model.showHiddenItems() }
                    }
                    NavigationLink { BrokenSiteReport() } label: {
                        Label("Report broken website", systemImage: "exclamationmark.bubble")
                    }
                    Button {
                        dismiss()
                        model.settingsStart = .privacy
                        model.isShowingSettings = true
                    } label: {
                        Label("Privacy & Protection", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle(model.selectedSite ?? "Protection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var protection: some View {
        let prefs = model.selectedProtection
        let enabled = prefs.blockingEnabled != false
        return Section {
            if model.settings.contentBlocking {
                Toggle(isOn: Binding(get: { enabled }, set: { _ in model.toggleBlockingForSelectedSite() })) {
                    Label("Protect this site", systemImage: enabled ? "checkmark.shield.fill" : "shield.slash")
                }
                if enabled && model.settings.pageFiltering {
                    Toggle("Scriptlets and extended CSS", isOn: Binding(
                        get: { prefs.pageFilteringDisabled != true },
                        set: { on in model.updateProtection { $0.pageFilteringDisabled = on ? nil : true } }))
                }
                if enabled && model.settings.shields.cleanLinks {
                    Toggle("Clean tracking parameters", isOn: Binding(
                        get: { prefs.linkCleaningDisabled != true },
                        set: { on in model.updateProtection(reload: false) { $0.linkCleaningDisabled = on ? nil : true } }))
                }
                if enabled && model.settings.shields.dismissBanners {
                    Toggle("Dismiss cookie banners", isOn: Binding(
                        get: { prefs.bannerDismissalDisabled != true },
                        set: { on in model.updateProtection { $0.bannerDismissalDisabled = on ? nil : true } }))
                }
            } else {
                Label("Poyolu Shields is off", systemImage: "shield.slash")
            }
        } header: {
            Text("Poyolu Shields · " + model.settings.protectionMode.rawValue.capitalized)
        } footer: {
            if model.selectedMode == .private { Text("Site changes last until you close all private tabs.") }
        }
    }

    private func deny(_ key: WritableKeyPath<SitePreferences, Bool?>) -> Binding<Bool> {
        Binding(get: { model.selectedProtection[keyPath: key] == true },
                set: { on in model.updateProtection(reload: false) { $0[keyPath: key] = on ? true : nil } })
    }

    private var access: some View {
        Section {
            DisclosureGroup("Site permissions") {
                Toggle("JavaScript", isOn: Binding(
                    get: { model.isJavaScriptOnForSelectedSite },
                    set: { _ in model.toggleJavaScriptForSelectedSite() }))
                if model.settings.shields.denyCamera { Text("Camera blocked globally") }
                else { Toggle("Block camera", isOn: deny(\.denyCamera)) }
                if model.settings.shields.denyMicrophone { Text("Microphone blocked globally") }
                else { Toggle("Block microphone", isOn: deny(\.denyMicrophone)) }
                if #available(iOS 27.0, *) {
                    if model.settings.shields.denyLocation { Text("Location blocked globally") }
                    else { Toggle("Block location", isOn: deny(\.denyLocation)) }
                }
            }
            if model.selectedProtection.hasShieldOverrides {
                Button("Use global settings") { model.updateProtection { $0.resetShields() } }
            }
        }
    }

    private var statistics: some View {
        let page = model.selectedWebTab
        let hosts = page?.blockedHosts ?? [:]
        let top = hosts.keys.sorted { (hosts[$0] ?? 0) > (hosts[$1] ?? 0) }.prefix(8)
        return Section {
            if model.settings.shields.estimates && model.settings.contentBlocking && model.selectedProtection.blockingEnabled != false {
                LabeledContent("Estimated matches", value: (page?.blockedCount ?? 0).formatted())
            } else {
                LabeledContent("Estimated matches", value: "Off")
            }
            LabeledContent("Popups and redirects stopped", value: (page?.stoppedNavigations ?? 0).formatted())
            if !top.isEmpty && model.settings.shields.estimates && model.settings.contentBlocking && model.selectedProtection.blockingEnabled != false {
                DisclosureGroup("Top matching hosts") {
                    ForEach(Array(top), id: \.self) { host in
                        LabeledContent(host, value: (hosts[host] ?? 0).formatted())
                    }
                }
            }
            if model.blocker.isUpdating || model.blocker.isCompiling {
                Label("Updating filters…", systemImage: "arrow.triangle.2.circlepath")
            } else {
                LabeledContent("WebKit rules", value: model.blocker.compiledRuleCount.formatted())
            }
        } footer: {
            Text("WebKit doesn’t report every block. Matches are estimated from page resources.")
        }
    }
}


private struct BrokenSiteReport: View {
    @Environment(BrowserModel.self) private var model
    @State private var problem = "Page does not load"
    @State private var notes = ""
    @State private var includeSite = false

    private var summary: String {
        let site = includeSite ? model.selectedSite ?? "Unknown" : "Omitted"
        let policy = model.shields(for: model.selectedTab?.url, mode: model.selectedMode)
        let level = policy.enabled ? model.settings.protectionMode.rawValue : "off"
        let build = Bundle.main.object(forInfoDictionaryKey: "PoyoluBuildNumber") as? String ?? "local"
        return [
            "Poyolu \(build) · \(problem)", "Site · \(site)", "Shields · \(level)",
            "Scriptlets · \(policy.scripts)", "JavaScript · \(policy.javaScript)",
            "Banner dismissal · \(policy.banners)", "WebKit rules · \(model.blocker.compiledRuleCount)", notes
        ].joined(separator: "\n")
    }

    var body: some View {
        Form {
            Section {
                Picker("Problem", selection: $problem) {
                    ForEach(["Page does not load", "Video fails", "Sign-in fails", "Content missing", "Ads visible", "Other"], id: \.self) { Text($0) }
                }
                Toggle("Include site domain", isOn: $includeSite)
                TextField("What happened?", text: $notes, axis: .vertical).lineLimit(2...5)
            } footer: {
                Text("Only the text below will be shared. Leave out passwords and personal details.")
            }
            Section("Preview") {
                Text(summary).font(.footnote).textSelection(.enabled)
                ShareLink(item: summary) { Label("Share report", systemImage: "square.and.arrow.up") }
            }
        }
        .navigationTitle("Report broken website")
        .navigationBarTitleDisplayMode(.inline)
    }
}
