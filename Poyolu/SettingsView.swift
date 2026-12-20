import PoyoluCore
import SwiftUI
import UniformTypeIdentifiers

/// Settings > Advanced: what opens at launch, downloads, backups, the
/// performance timings.
struct AdvancedSettingsView: View {
    @Environment(BrowserModel.self) private var model
    let open: (SettingsPane) -> Void

    @State private var exportFile: BackupFile?
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var pendingImport: PendingImport?
    @State private var message: SettingsMessage?

    var body: some View {
        Form {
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

            Section("Browsing") {
                SpotLinkRow(title: "Downloads") { open(.downloads) }
                    .listRowInsets(EdgeInsets())
            }

            Section {
                Button("Export Backup…", action: export)
                Button("Import Backup…") { isImporting = true }
            } header: {
                Text("Backup")
            } footer: {
                Text("Backups include your shared Essentials and the active profile’s open normal tabs. They never include Private tabs, browsing history, cookies, passwords or other website data.")
            }

            Section("Diagnostics") {
                SpotLinkRow(title: "Performance") { open(.performance) }
                    .listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Advanced")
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

    static func backupFilename() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "Poyolu Backup \(formatter.string(from: Date()))"
    }
}

/// The CI build ID is embedded in distributed IPAs; keep it separate from
/// Apple's bundle build number so existing signing/version metadata stays intact.
struct AppBuildIdentity {
    let version: String
    let build: String

    init(info: [String: Any]) {
        version = info["CFBundleShortVersionString"] as? String ?? "Unavailable"
        if let run = info["PoyoluBuildNumber"] as? String, Int(run).map({ $0 > 0 }) == true {
            build = run
        } else if let bundleBuild = info["CFBundleVersion"] as? String, !bundleBuild.isEmpty {
            build = "Local (\(bundleBuild))"
        } else {
            build = "Local"
        }
    }
}

struct AboutSettingsView: View {
    private let identity = AppBuildIdentity(info: Bundle.main.infoDictionary ?? [:])

    // Update this list when cutting a new user-facing build.
    private let changes = [
        "Choose Select Tabs in the tab overview menu to group pages into collapsible Tab Islands, move them together or close them in one action.",
        "Undo a bulk close from the overview or its menu. Pinned tabs stay open. Private tabs cannot be recovered.",
        "Open full-screen Settings over frosted glass, or choose a flat gray background. Find controls with animated search and turn off Settings motion any time.",
        "Translate longer pages and open articles in Reader more reliably.",
        "Force a wider desktop layout on sites that still look mobile.",
        "Undo a hidden item or restore all hidden items for a site. Choices are saved on normal tabs.",
        "Use the cleaner page menu or tap the checkmark in the tab overview to return to the Start Page."
    ]

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: identity.version)
                LabeledContent("Build", value: identity.build)
            } footer: {
                Text("The version labels the release. The build identifies the exact package you installed.")
            }

            Section("What’s New") {
                ForEach(changes, id: \.self) { change in
                    Text(change)
                }
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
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
                    Text("Restoring replaces your current \(preview.currentEssentialsCount) Essentials and \(preview.currentNormalTabCount) normal tabs. Only the active profile’s tabs are replaced. Other profiles and Private tabs stay as they are.")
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
