import PoyoluCore
import SwiftUI

/// Content blocking: master switch, filter lists, updates and sites where
/// blocking is off.
struct BlockingSettingsView: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        let blocker = model.blocker
        Form {
            Section {
                Toggle("Block Ads, Trackers and Cookie Banners", isOn: Binding(
                    get: { model.settings.contentBlocking },
                    set: { value in model.updateSettings { $0.contentBlocking = value } }))
            } footer: {
                Text("Uses WebKit content blockers for network and element-hiding rules, plus scripts for the scriptlet rules Poyolu supports. Some filter syntax can't run on iOS and is skipped; counts are estimates.")
            }

            if model.settings.contentBlocking {
                Section {
                    ForEach(FilterListCatalog.all) { list in
                        Toggle(isOn: Binding(
                            get: { model.settings.enabledFilterLists.contains(list.id) },
                            set: { on in
                                model.updateSettings { settings in
                                    settings.enabledFilterLists.removeAll { $0 == list.id }
                                    if on { settings.enabledFilterLists.append(list.id) }
                                }
                            })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(list.name)
                                Text(detail(for: list.id, summary: list.summary))
                                    .font(.caption)
                                    .foregroundStyle(blocker.statuses[list.id]?.lastError == nil ? Color.secondary : Color.red)
                            }
                        }
                    }
                } header: {
                    Text("Filter Lists")
                }

                Section {
                    Button {
                        Task { await model.recompileBlocking(download: true) }
                    } label: {
                        HStack {
                            Text("Update Filter Lists Now")
                            Spacer()
                            if blocker.isUpdating || blocker.isCompiling { ProgressView() }
                        }
                    }
                    .disabled(blocker.isUpdating)
                    if let date = blocker.lastUpdated {
                        LabeledContent("Last Updated", value: date.formatted(.relative(presentation: .named)))
                    }
                    LabeledContent("Rules in Use", value: blocker.compiledRuleCount.formatted())
                    if let error = blocker.lastCompileError {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Lists update automatically every few days when Poyolu opens.")
                }

                let disabled = model.sitePreferences.blockingDisabledSites
                if !disabled.isEmpty {
                    Section("Blocking Off For") {
                        ForEach(disabled, id: \.self) { site in
                            Text(site)
                        }
                        .onDelete { offsets in
                            for index in offsets { model.enableBlocking(on: disabled[index]) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Content Blocking")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detail(for id: String, summary: String) -> String {
        guard let status = model.blocker.statuses[id] else { return "\(summary) · not downloaded yet" }
        if let error = status.lastError { return error }
        let rules = status.networkRules + status.cosmeticRules + status.scriptlets
        return "\(summary) · \(rules.formatted()) rules, \(status.unsupported.formatted()) skipped"
    }
}

/// Where normal downloads are saved.
struct DownloadSettingsView: View {
    @Environment(BrowserModel.self) private var model
    @State private var isPickingFolder = false

    var body: some View {
        let downloads = model.downloads
        Form {
            Section {
                LabeledContent("Save To", value: downloads.customFolderName ?? "Poyolu › Downloads")
                Button("Choose Folder…") { isPickingFolder = true }
                if downloads.customFolderName != nil {
                    Button("Use Poyolu’s Downloads Folder") { downloads.clearCustomFolder() }
                }
            } footer: {
                Text("Poyolu’s Downloads folder is in Files › On My iPhone › Poyolu. Private downloads always ask where to save and are never listed.")
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { downloads.setCustomFolder(url) }
        }
    }
}

/// Sites whose Private tabs keep their sign-ins.
struct PrivateSignInsView: View {
    @Environment(BrowserModel.self) private var model
    @State private var isConfirmingForget = false

    var body: some View {
        let sites = model.privateSignIns.sites
        Form {
            Section {
                ForEach(sites, id: \.self) { site in
                    Text(site)
                }
                .onDelete { offsets in
                    let chosen = offsets.map { sites[$0] }
                    Task { for site in chosen { await model.removePrivateSignIn(site: site) } }
                }
            } footer: {
                Text("Turn on Stay Signed In from the ⋯ menu in a Private tab. Each site keeps its own storage on this device only, separate from normal browsing and from other sites. It isn't included in backups.")
            }
            if !sites.isEmpty {
                Section {
                    Button("Forget Private Sign-ins", role: .destructive) { isConfirmingForget = true }
                }
            }
        }
        .overlay {
            if sites.isEmpty {
                ContentUnavailableView("No Private Sign-ins", systemImage: "person.badge.key")
            }
        }
        .navigationTitle("Private Sign-ins")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Forget all Private sign-ins?", isPresented: $isConfirmingForget, titleVisibility: .visible) {
            Button("Forget Private Sign-ins", role: .destructive) {
                Task { await model.forgetAllPrivateSignIns() }
            }
        } message: {
            Text("You'll be signed out of these sites in Private tabs.")
        }
    }
}
