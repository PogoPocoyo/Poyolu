import PoyoluCore
import SwiftUI

struct ProtectionDashboard: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.poyoluLowPower) private var saving
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage(SettingsAppearance.flatKey) private var flat = false
    @State private var showingHosts = false
    @State private var showingPermissions = false

    private var motion: Animation? { reduced || saving ? nil : PoyoluMotion.rearrange }
    private var enabled: Bool { model.settings.contentBlocking && model.selectedProtection.blockingEnabled != false }
    private var estimates: Bool { enabled && model.settings.shields.estimates }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    identity
                    statistics
                    protection
                    access
                    actions
                }
                .padding(.horizontal, PoyoluSpacing.screen)
                .padding(.bottom, PoyoluSpacing.bottom)
            }
            .environment(\.spotGroupGlass, !solid && !flat)
            .foregroundStyle(.white)
            .tint(.white)
            .containerBackground(Color.clear, for: .navigation)
            .navigationTitle("Poyolu Shields")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { SheetDoneButton { dismiss() } }
            }
        }
    }

    private var identity: some View {
        let state = ShieldStatus(model)
        let level = model.settings.protectionMode.rawValue.capitalized
        return HStack(spacing: 10) {
            ShieldGlyph(state: state, ink: .white, large: true)
                .background(Circle().fill(.white.opacity(0.09)))
            VStack(alignment: .leading, spacing: 3) {
                Text(model.selectedSite ?? "This website")
                    .font(.headline).lineLimit(2).truncationMode(.middle)
                Text(state == .off || level == state.label ? state.label : "\(state.label) · \(level)")
                    .font(PoyoluTypography.secondary).foregroundStyle(Spot.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .padding(.vertical, 12)
    }

    private var statistics: some View {
        let page = model.selectedWebTab
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 8) {
            layout {
                statistic("Estimated matches", value: estimates ? page?.blockedCount ?? 0 : nil)
                statistic("Popups & redirects stopped", value: page?.stoppedNavigations ?? 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("Activity details", isExpanded: $showingHosts) {
                VStack(alignment: .leading, spacing: 10) {
                    if model.blocker.isUpdating || model.blocker.isCompiling {
                        Label("Updating filters…", systemImage: "arrow.triangle.2.circlepath")
                    } else {
                        LabeledContent("WebKit rules", value: model.blocker.compiledRuleCount.formatted())
                    }
                    if showingHosts && estimates, let hosts = page?.blockedHosts, !hosts.isEmpty {
                        Text("Top matching hosts").font(PoyoluTypography.section)
                        let top = hosts.keys.sorted {
                            let a = hosts[$0] ?? 0, b = hosts[$1] ?? 0
                            return a == b ? $0 < $1 : a > b
                        }.prefix(8)
                        ForEach(Array(top), id: \.self) { host in
                            LabeledContent(host, value: (hosts[host] ?? 0).formatted())
                        }
                    }
                    Text("WebKit doesn’t report every block. Matches are estimated from page resources.")
                        .foregroundStyle(Spot.secondary)
                }
                .font(PoyoluTypography.secondary)
                .padding(.vertical, 8)
            }
            .font(.subheadline)
            .frame(minHeight: PoyoluSpacing.touch)
            .padding(.horizontal, PoyoluSpacing.row)
        }
    }

    private func statistic(_ title: String, value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value?.formatted() ?? "Off")
                .font(PoyoluTypography.title.monospacedDigit())
                .contentTransition(reduced || saving ? .identity : .numericText())
                .animation(motion, value: value)
            Text(title).font(PoyoluTypography.secondary).foregroundStyle(Spot.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, PoyoluSpacing.row)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(PoyoluSurfaces.group.fill(.white.opacity(0.09)))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var protection: some View {
        let prefs = model.selectedProtection
        SpotGroup {
            if model.settings.contentBlocking {
                SpotToggleRow(title: "Protect this site", isOn: enabled) { on in
                    if on != enabled { model.toggleBlockingForSelectedSite() }
                }
                if enabled && model.settings.pageFiltering {
                    SpotToggleRow(title: "Scriptlets and extended CSS", isOn: prefs.pageFilteringDisabled != true) { on in
                        model.updateProtection { $0.pageFilteringDisabled = on ? nil : true }
                    }
                }
                if enabled && model.settings.shields.cleanLinks {
                    SpotToggleRow(title: "Clean tracking parameters", isOn: prefs.linkCleaningDisabled != true) { on in
                        model.updateProtection(reload: false) { $0.linkCleaningDisabled = on ? nil : true }
                    }
                }
                if enabled && model.settings.shields.dismissBanners {
                    SpotToggleRow(title: "Dismiss cookie banners", isOn: prefs.bannerDismissalDisabled != true) { on in
                        model.updateProtection { $0.bannerDismissalDisabled = on ? nil : true }
                    }
                }
            } else {
                SpotLinkRow(title: "Poyolu Shields is off", subtitle: "Open global settings", action: openPrivacy)
            }
        }
        .animation(motion, value: enabled)
        if model.selectedMode == .private {
            Text("Site changes last until you close all private tabs.")
                .font(PoyoluTypography.secondary).foregroundStyle(Spot.secondary)
                .padding(.horizontal, PoyoluSpacing.row).padding(.top, 8)
        }
    }

    @ViewBuilder private func permission(_ title: String, blocked: Bool,
                                         key: WritableKeyPath<SitePreferences, Bool?>) -> some View {
        if blocked { SpotRow(title: "\(title) blocked globally") }
        else {
            SpotToggleRow(title: "Block " + title.lowercased(), isOn: model.selectedProtection[keyPath: key] == true) { on in
                model.updateProtection(reload: false) { $0[keyPath: key] = on ? true : nil }
            }
        }
    }

    private var access: some View {
        SpotGroup {
            Button { withAnimation(motion) { showingPermissions.toggle() } } label: {
                SpotRow(title: "Site permissions") {
                    Image(systemName: showingPermissions ? "chevron.down" : "chevron.right")
                        .font(PoyoluTypography.section).foregroundStyle(Spot.secondary)
                }
            }
            .buttonStyle(PoyoluControls())
            .accessibilityValue(showingPermissions ? "Expanded" : "Collapsed")
            if showingPermissions {
                SpotToggleRow(title: "JavaScript", isOn: model.isJavaScriptOnForSelectedSite) { _ in
                    model.toggleJavaScriptForSelectedSite()
                }
                permission("Camera", blocked: model.settings.shields.denyCamera, key: \.denyCamera)
                permission("Microphone", blocked: model.settings.shields.denyMicrophone, key: \.denyMicrophone)
                if #available(iOS 27.0, *) {
                    permission("Location", blocked: model.settings.shields.denyLocation, key: \.denyLocation)
                }
            }
            if model.selectedProtection.hasShieldOverrides {
                action("Use global settings", symbol: "arrow.counterclockwise") { model.updateProtection { $0.resetShields() } }
            }
        }
        .padding(.top, PoyoluSpacing.section)
    }

    private func openPrivacy() {
        dismiss()
        model.settingsStart = .privacy
        model.isShowingSettings = true
    }

    private func action(_ title: String, symbol: String, run: @escaping () -> Void) -> some View {
        Button(action: run) { actionLabel(title, symbol: symbol) }.buttonStyle(PoyoluControls())
    }

    private func actionLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(PoyoluTypography.row)
            .padding(.horizontal, PoyoluSpacing.row).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: PoyoluSpacing.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
    }

    private var actions: some View {
        SpotGroup {
            action("Hide distracting items", symbol: "eye.slash") { dismiss(); model.setHidingItems(true) }
            if model.hiddenItemCountForSelectedSite > 0 {
                action("Undo last hidden item", symbol: "arrow.uturn.backward") { model.restoreLastHiddenItem() }
                action("Restore all hidden items", symbol: "eye") { model.showHiddenItems() }
            }
            NavigationLink { BrokenSiteReport() } label: {
                actionLabel("Report broken website", symbol: "exclamationmark.bubble")
            }
            .buttonStyle(PoyoluControls())
            action("Privacy & Protection", symbol: "slider.horizontal.3", run: openPrivacy)
        }
        .padding(.top, PoyoluSpacing.section)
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
        .poyoluForm()
        .navigationTitle("Report broken website")
        .navigationBarTitleDisplayMode(.inline)
    }
}
