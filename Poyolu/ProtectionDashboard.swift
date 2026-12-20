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
                Section {
                    Button {
                        dismiss()
                        model.setHidingItems(true)
                    } label: { Label("Hide distracting items", systemImage: "eye.slash") }
                    if model.hiddenItemCountForSelectedSite > 0 {
                        Button("Undo last hidden item") { model.restoreLastHiddenItem() }
                        Button("Restore all hidden items") { model.showHiddenItems() }
                    }
                    NavigationLink {
                        BlockingSettingsView()
                    } label: {
                        Label("Protection & filter lists", systemImage: "slider.horizontal.3")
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
                if enabled && model.dismissCookieBanners && model.settings.protectionMode != .standard {
                    Toggle("Dismiss cookie banners", isOn: Binding(
                        get: { prefs.bannerDismissalDisabled != true },
                        set: { on in model.updateProtection { $0.bannerDismissalDisabled = on ? nil : true } }))
                }
            } else {
                Button("Enable protection for all sites") { model.updateSettings { $0.contentBlocking = true } }
            }
        } header: {
            Text(model.settings.protectionMode.rawValue.capitalized)
        } footer: {
            if model.selectedMode == .private { Text("Site changes last until you close all private tabs.") }
        }
    }

    private var statistics: some View {
        let page = model.selectedWebTab
        let hosts = page?.blockedHosts ?? [:]
        let top = hosts.keys.sorted { (hosts[$0] ?? 0) > (hosts[$1] ?? 0) }.prefix(8)
        return Section {
            LabeledContent("Estimated matches", value: (page?.blockedCount ?? 0).formatted())
            LabeledContent("Popups and redirects stopped", value: (page?.stoppedNavigations ?? 0).formatted())
            if !top.isEmpty {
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
