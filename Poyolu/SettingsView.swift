import PoyoluCore
import PoyoluSync
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(SyncModel.self) private var sync
    @Environment(ZenPasswordsModel.self) private var passwords
    @Environment(\.dismiss) private var dismiss

    @State private var exportFile: BackupFile?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var pendingImport: PendingImport?
    @State private var message: SettingsMessage?
    @AppStorage(PoyoluMaterial.storageKey) private var material = PoyoluMaterial.liquidGlass.rawValue
    @AppStorage(PageShots.enabledKey) private var pageSnapshots = true
    @AppStorage(StartLayout.columnsKey) private var columns = StartLayout.defaultColumns

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    profileHeader
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }

                Section {
                    Picker("On Launch", selection: launchBehavior) {
                        ForEach(LaunchBehavior.allCases, id: \.self) { behavior in
                            Text(behavior.displayName).tag(behavior)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("On Launch")
                } footer: {
                    Text("Your normal tabs are kept either way. Private tabs are never restored.")
                }

                Section {
                    Picker("Material", selection: $material) {
                        ForEach(PoyoluMaterial.allCases) { option in
                            Text(option.title).tag(option.rawValue)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Card Columns")
                        Picker("Card Columns", selection: $columns) {
                            Text("1").tag(1)
                            Text("2").tag(2)
                            Text("3").tag(3)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    .padding(.vertical, 4)
                    Toggle("Page Snapshots", isOn: $pageSnapshots)
                        .onChange(of: pageSnapshots) { _, on in
                            if !on { PageShots.shared.removeAll() }
                        }
                } header: {
                    Text("Appearance")
                } footer: {
                    Text("Liquid Glass needs iOS 26. Earlier versions of iOS use Frosted. Card Columns sets how many cards sit side by side on the start page and in your tabs. Page Snapshots keeps a picture of how each page looks when it loads, for those cards. Private tabs never save one, and clearing history removes them.")
                }

                Section("Search") {
                    Picker("Search Engine", selection: searchEngine) {
                        ForEach(SearchEngine.allCases, id: \.self) { engine in
                            Text(engine.displayName).tag(engine)
                        }
                    }
                }

                Section("Sync & Passwords") {
                    NavigationLink {
                        AccountView {
                            dismiss()
                            // Let Settings finish closing before the next sheet opens.
                            Task {
                                try? await Task.sleep(for: .milliseconds(500))
                                model.isShowingSyncedTabs = true
                            }
                        }
                        .environment(sync)
                    } label: {
                        LabeledContent("Mozilla Account", value: sync.isSignedIn ? (sync.email ?? "Signed In") : "Not Signed In")
                    }
                    NavigationLink {
                        PasswordsSettingsView()
                            .environment(model)
                            .environment(sync)
                            .environment(passwords)
                    } label: {
                        Text("Passwords & Passkeys")
                    }
                }

                Section("Browsing") {
                    NavigationLink {
                        BlockingSettingsView().environment(model)
                    } label: {
                        LabeledContent("Content Blocking", value: model.settings.contentBlocking ? "On" : "Off")
                    }
                    Picker("Links to Other Apps", selection: externalApps) {
                        ForEach(ExternalAppSetting.allCases, id: \.self) { setting in
                            Text(setting.displayName).tag(setting)
                        }
                    }
                    NavigationLink("Downloads") {
                        DownloadSettingsView().environment(model)
                    }
                    Toggle("Hide Toolbar When Scrolling", isOn: hideToolbar)
                }

                Section {
                    Toggle("Lock Private Tabs", isOn: lockPrivate)
                    NavigationLink {
                        PrivateSignInsView().environment(model)
                    } label: {
                        LabeledContent("Private Sign-ins", value: "\(model.privateSignIns.sites.count)")
                    }
                } header: {
                    Text("Private Browsing")
                } footer: {
                    Text("Locking asks for Face ID or your passcode before showing Private tabs after you leave Poyolu. Private tabs never appear in history, backups or restored tabs.")
                }

                Section {
                    Button("Export Backup…", action: export)
                    Button("Import Backup…") { isImporting = true }
                } header: {
                    Text("Backup")
                } footer: {
                    Text("Backups include your local Essentials and open normal tabs. They never include Private tabs, browsing history, cookies, passwords or other website data.")
                }

                Section("About") {
                    LabeledContent("Version", value: Self.versionString)
                    NavigationLink("Performance") {
                        PerformanceView()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetDoneButton { dismiss() }
                }
            }
            .fileExporter(isPresented: $isExporting, document: exportFile, contentType: .json,
                          defaultFilename: Self.backupFilename()) { result in
                exportFile = nil
                switch result {
                case .success:
                    message = SettingsMessage(title: "Backup Exported",
                                              text: "Your Essentials and normal tabs were saved.")
                case .failure(let error):
                    if (error as? CocoaError)?.code == .userCancelled { return }
                    message = SettingsMessage(title: "Couldn't Export Backup", text: error.localizedDescription)
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                handleImport(result)
            }
            .sheet(item: $pendingImport) { pending in
                ImportPreviewView(pending: pending) {
                    model.applyImport(pending)
                    pendingImport = nil
                    message = SettingsMessage(title: "Backup Restored",
                                              text: "Your Essentials and normal tabs were replaced.")
                }
            }
            .alert(item: $message) { message in
                Alert(title: Text(message.title), message: Text(message.text))
            }
            .scrollContentBackground(.hidden)
            .background(Theme.canvas.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
    }

    /// Big and bold at the top, like a profile: who Poyolu syncs as.
    private var profileHeader: some View {
        let initial = sync.isSignedIn ? (sync.email?.first.map { String($0).uppercased() } ?? "P") : "P"
        return VStack(spacing: 8) {
            Text(initial)
                .font(.system(size: 36, weight: .heavy))
                .foregroundStyle(Theme.canvas)
                .frame(width: 88, height: 88)
                .background(Circle().fill(Theme.sand))
                .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 4).padding(-4))
                .accessibilityHidden(true)
            Text(sync.isSignedIn ? (sync.email ?? "Signed In") : "Poyolu")
                .scaledFont(28, weight: .heavy, relativeTo: .title)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(sync.isSignedIn ? "Mozilla account · syncing with Zen" : "Not signed in to sync")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private var launchBehavior: Binding<LaunchBehavior> {
        Binding(get: { model.settings.launchBehavior },
                set: { value in model.updateSettings { $0.launchBehavior = value } })
    }

    private var externalApps: Binding<ExternalAppSetting> {
        Binding(get: { model.settings.externalApps },
                set: { value in model.updateSettings { $0.externalApps = value } })
    }

    private var hideToolbar: Binding<Bool> {
        Binding(get: { model.settings.hideToolbarOnScroll },
                set: { value in model.updateSettings { $0.hideToolbarOnScroll = value } })
    }

    private var lockPrivate: Binding<Bool> {
        Binding(get: { model.settings.lockPrivateTabs },
                set: { value in model.updateSettings { $0.lockPrivateTabs = value } })
    }

    private var searchEngine: Binding<SearchEngine> {
        Binding(get: { model.settings.searchEngine },
                set: { value in model.updateSettings { $0.searchEngine = value } })
    }

    private func export() {
        do {
            exportFile = try model.makeBackupFile()
            isExporting = true
        } catch {
            message = SettingsMessage(title: "Couldn't Export Backup", text: error.localizedDescription)
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            message = SettingsMessage(title: "Couldn't Open File", text: error.localizedDescription)
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                // Validation happens here; nothing changes until the user confirms.
                pendingImport = try model.prepareImport(data)
            } catch let error as BackupError {
                message = SettingsMessage(title: "Couldn't Import Backup",
                                          text: "\(error.description) Nothing was changed.")
            } catch {
                message = SettingsMessage(title: "Couldn't Import Backup",
                                          text: "\(error.localizedDescription) Nothing was changed.")
            }
        }
    }

    static var versionString: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    static func backupFilename() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "Poyolu Backup \(formatter.string(from: Date()))"
    }
}

private struct SettingsMessage: Identifiable {
    let id = UUID()
    let title: String
    let text: String
}

/// Shows exactly what a backup contains and what it replaces, and asks
/// before replacing anything.
struct ImportPreviewView: View {
    let pending: PendingImport
    let onReplace: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirming = false

    private var preview: BackupPreview { pending.preview }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Created", value: preview.createdAt.formatted(date: .abbreviated, time: .shortened))
                    LabeledContent("Essentials", value: "\(preview.essentials.count)")
                    LabeledContent("Normal Tabs", value: "\(preview.tabs.count)")
                } footer: {
                    Text("Restoring replaces your current \(preview.currentEssentialsCount) Essentials and \(preview.currentNormalTabCount) normal tabs. Open Private tabs stay as they are.")
                }

                if !preview.essentials.isEmpty {
                    Section("Essentials") {
                        ForEach(Array(preview.essentials.enumerated()), id: \.offset) { _, item in
                            itemRow(item)
                        }
                    }
                }
                if !preview.tabs.isEmpty {
                    Section("Tabs") {
                        ForEach(Array(preview.tabs.enumerated()), id: \.offset) { _, item in
                            itemRow(item)
                        }
                    }
                }
            }
            .navigationTitle("Restore Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Replace…", role: .destructive) { isConfirming = true }
                }
            }
            .confirmationDialog("Replace your Essentials and normal tabs?", isPresented: $isConfirming,
                                titleVisibility: .visible) {
                Button("Replace", role: .destructive, action: onReplace)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This can't be undone unless you have another backup.")
            }
        }
    }

    private func itemRow(_ item: BackupDocument.Item) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title.isEmpty ? AddressResolver.displayHost(for: item.url) : item.title)
                .lineLimit(1)
            Text(item.url.absoluteString)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
