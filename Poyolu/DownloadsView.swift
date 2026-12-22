import LocalAuthentication
import PoyoluCore
import QuickLook
import SwiftUI
import UIKit

/// The Library owns navigation. This list is the sole normal download surface.
struct DownloadsView: View {
    @Environment(BrowserModel.self) private var model
    @State private var previewURL: URL?
    @State private var previewAccess: DownloadManager.FileAccess?
    @State private var sharing: DownloadManager.FileAccess?
    @State private var pending: Pending?
    @State private var unavailable = false
    @State private var expanded = false

    private enum Action: String {
        case delete = "Delete File", remove = "Remove from List"
        case cancel = "Cancel Download", restart = "Restart from Beginning"
    }
    private struct Pending {
        let action: Action
        let record: DownloadRecord

        var message: String {
            switch action {
            case .delete: return "Delete “\(record.filename)” from storage?"
            case .remove: return "Removing this entry also discards any partial file."
            case .cancel: return "Cancel “\(record.filename)” and discard its partial file?"
            case .restart: return "Download “\(record.filename)” again from the beginning?"
            }
        }
    }

    var body: some View {
        let downloads = model.downloads
        let groups = Dictionary(grouping: downloads.list.records, by: \.section)
        return List {
            Section {
                DisclosureGroup(isExpanded: $expanded) {
                    QueueControls()
                    Text(downloads.customFolderName.map { "Save to \($0)" } ?? "On My iPhone › Poyolu › Downloads")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("Up to two queued files per host. Some websites manage their own transfers.")
                        .font(.footnote).foregroundStyle(.secondary)
                } label: {
                    Label(downloads.held ? "Queue paused" : "Download queue", systemImage: "arrow.down.circle")
                        .font(.body.weight(.medium)).frame(minHeight: 44)
                }
            }.listRowBackground(Spot.groupFill)
            if model.selectedMode == .private && !model.isPrivateLocked &&
                (downloads.privatePausable || downloads.privateRetryCount > 0) {
                Section("Private session") { PrivateTransferControls() }
                    .listRowBackground(Spot.groupFill)
            }
            if groups.isEmpty {
                ContentUnavailableView("No Downloads", systemImage: "arrow.down.to.line",
                    description: Text("Normal downloads appear here. Private files go directly to Files."))
                    .listRowBackground(Color.clear)
            }
            ForEach(DownloadSection.allCases, id: \.self) { section in
                if let items = groups[section] {
                    Section {
                        ForEach(items) { record in
                            row(record)
                                .listRowBackground(Spot.groupFill)
                                .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 6))
                        }
                    } header: {
                        HStack {
                            Text("\(section.rawValue) · \(items.count)")
                            Spacer()
                            if section == .completed {
                                Button("Clear List") { downloads.clearFinished() }
                                    .font(.footnote.weight(.medium)).foregroundStyle(.tint)
                                    .frame(minHeight: 44).accessibilityLabel("Clear completed entries and keep files")
                            }
                        }.textCase(nil)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .contentMargins(.horizontal, PoyoluSpacing.screen, for: .scrollContent)
        .contentMargins(.top, 12, for: .scrollContent)
        .listSectionSpacing(12)
        .buttonStyle(.borderless)
        .quickLookPreview($previewURL)
        .onChange(of: previewURL) { _, url in if url == nil { previewAccess = nil } }
        .sheet(item: $sharing) { DownloadShare(file: $0) }
        .alert("File unavailable", isPresented: $unavailable) { Button("OK") {} }
            message: { Text("Check the original folder in Files and try again.") }
        .confirmationDialog(pending?.action.rawValue ?? "Download",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible, presenting: pending) { request in
                Button(request.action.rawValue, role: .destructive) { perform(request) }
                Button("Keep", role: .cancel) {}
            } message: { request in Text(request.message) }
    }

    private func perform(_ request: Pending) {
        let downloads = model.downloads
        guard let record = downloads.list.records.first(where: { $0.id == request.record.id }),
              record.state == request.record.state else { return }
        switch request.action {
        case .cancel: downloads.cancel(record.id)
        case .delete: unavailable = !downloads.deleteFile(record.id)
        case .remove: downloads.removeEntry(record.id)
        case .restart: downloads.retry(record, reset: true)
        }
    }

    private func open(_ record: DownloadRecord, share: Bool = false) {
        guard let file = model.downloads.previewFile(for: record) else { unavailable = true; return }
        if share { sharing = file }
        else { previewAccess = file; previewURL = file.url }
    }

    private func row(_ record: DownloadRecord) -> some View {
        HStack(spacing: 10) {
            if record.state == .finished {
                Button { open(record) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "doc.fill").font(.title2).foregroundStyle(.tint)
                        description(record)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Open in Quick Look")
            } else {
                description(record)
            }
            if model.downloads.placing.contains(record.id) {
                ProgressView().accessibilityLabel("Saving file")
            } else {
                primaryAction(record)
                Menu { actions(record) } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(width: 44, height: 44)
                }.accessibilityLabel("Actions for \(record.filename)")
            }
        }
        .frame(minHeight: 48)
    }

    private func description(_ record: DownloadRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(record.filename).font(.subheadline.weight(.semibold)).lineLimit(2).truncationMode(.middle)
            Group {
                if record.state == .finished {
                    let size = ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file)
                    Text([size, record.savedToFolder, recovery(record)].compactMap { $0 }.joined(separator: " · "))
                } else if record.state == .cancelled {
                    Text("Cancelled")
                } else if record.state == .failed {
                    Text(record.reason ?? "Transfer interrupted")
                    savedSize(record)
                } else if model.downloads.placing.contains(record.id) {
                    Text("Saving file…")
                } else if record.transfer == .running {
                    LiveTransfer(id: record.id, recovery: recovery(record))
                } else {
                    Text(status(record))
                    savedSize(record)
                }
            }.font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func savedSize(_ record: DownloadRecord) -> some View {
        if let count = record.receivedBytes, count > 0 {
            let received = ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
            let total = record.expectedBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            Text(total.map { "\(received) of \($0)" } ?? "\(received) received").monospacedDigit()
        }
    }

    private func recovery(_ record: DownloadRecord) -> String? {
        switch record.recovery {
        case .resumed: "Resumed"
        case .restarted: "Restarted from beginning"
        case nil: nil
        }
    }

    private func status(_ record: DownloadRecord) -> String {
        switch record.transfer {
        case .queued: return (record.priority ?? 0) < 0 ? "Priority" : "Waiting in queue"
        case .waiting:
            guard let retry = record.retryAt else { return "Waiting to retry" }
            return "Retry \(record.attempts ?? 1) of 3 at \(retry.formatted(date: .omitted, time: .standard))"
        case .pausing: return "Pausing…"
        case .paused: return record.reason ?? (record.engine == .direct ? "Paused · May restart if the file changed" : "Paused")
        default: return "Preparing…"
        }
    }

    @ViewBuilder private func primaryAction(_ record: DownloadRecord) -> some View {
        let downloads = model.downloads
        if downloads.canPause(record) {
            control("Pause", "pause.fill") { downloads.pause(record.id) }
        } else if (record.transfer == .paused || record.state == .failed) && downloads.canRetry(record) {
            let paused = record.transfer == .paused
            control(paused ? "Resume or restart" : "Retry", paused ? "play.fill" : "arrow.clockwise") {
                downloads.retry(record)
            }
        } else if record.state == .finished {
            control("Share", "square.and.arrow.up") { open(record, share: true) }
        }
    }

    private func control(_ label: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44)
        }.accessibilityLabel(label)
    }

    @ViewBuilder private func actions(_ record: DownloadRecord) -> some View {
        let downloads = model.downloads
        if record.transfer == .queued {
            Button("Download Next", systemImage: "arrow.up") { downloads.prioritize(record.id) }
        }
        if downloads.canPause(record) {
            Button("Pause", systemImage: "pause") { downloads.pause(record.id) }
        }
        if (record.transfer == .paused || record.state == .failed) && downloads.canRetry(record) {
            Button(record.state == .failed ? "Retry" : "Resume if Possible", systemImage: "play") {
                downloads.retry(record)
            }
            if record.engine == .direct || (record.engine == .web && record.sourceURL != nil) {
                Button("Restart from Beginning…", systemImage: "arrow.clockwise") {
                    pending = Pending(action: .restart, record: record)
                }
            }
        }
        if record.state == .inProgress {
            Button("Cancel Download…", systemImage: "xmark", role: .destructive) {
                pending = Pending(action: .cancel, record: record)
            }
        } else {
            if record.state == .finished {
                Button("Open", systemImage: "eye") { open(record) }
                Button("Share", systemImage: "square.and.arrow.up") { open(record, share: true) }
            }
            Button("Remove from List", systemImage: "minus.circle") {
                if record.state == .failed { pending = Pending(action: .remove, record: record) }
                else { downloads.removeEntry(record.id) }
            }
            if record.state == .finished && (record.savedToFolder == nil || record.externalFolderBookmark != nil) {
                Button("Delete File…", systemImage: "trash", role: .destructive) {
                    pending = Pending(action: .delete, record: record)
                }
            }
        }
    }
}

/// Only mounted active rows observe the progress dictionaries.
private struct LiveTransfer: View {
    @Environment(BrowserModel.self) private var model
    let id: UUID
    let recovery: String?
    @State private var stale: TimeInterval?
    var body: some View {
        let fraction = model.downloads.activeProgress[id]
        ProgressView(value: fraction).progressViewStyle(.linear)
        if let recovery { Text(recovery) }
        if let sample = model.downloads.details[id] {
            Text(stale == sample.sampledAt ? sample.size : sample.status)
                .monospacedDigit()
                .task(id: sample.sampledAt) {
                    guard sample.size != sample.status else { return }
                    let age = ProcessInfo.processInfo.systemUptime - sample.sampledAt
                    do { try await Task.sleep(for: .seconds(max(0, 5 - age))) } catch { return }
                    stale = sample.sampledAt
                }
        } else {
            Text(fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "Downloading…")
                .monospacedDigit()
        }
    }
}

private struct DownloadShare: UIViewControllerRepresentable {
    let file: DownloadManager.FileAccess
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Covers Private tabs until Face ID or the device passcode unlocks them.
struct PrivateLockView: View {
    @Environment(BrowserModel.self) private var model

    /// "Face ID", "Touch ID" or "Passcode", for the unlock button.
    private var method: (name: String, symbol: String) {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return ("Face ID", "faceid")
        case .touchID: return ("Touch ID", "touchid")
        case .opticID: return ("Optic ID", "opticid")
        default: return ("Passcode", "lock.open")
        }
    }

    var body: some View {
        ZStack {
            // Private's look: black and white only, the page hidden behind.
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.bottom, 4)
                Text("Private Tabs Locked")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                Text("Unlock to see your Private tabs.")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.6))
                Button {
                    Task { await model.unlockPrivateTabs() }
                } label: {
                    Label("Unlock with \(method.name)", systemImage: method.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .frame(height: 50)
                        .contentShape(Capsule())
                }
                .buttonStyle(SinkButtonStyle())
                .spotGlass(Capsule())
                .padding(.top, 10)
                if let error = model.privateUnlockError {
                    Text(error).font(.footnote).foregroundStyle(.white.opacity(0.75))
                }
                Button("Switch to Normal Tabs") {
                    model.switchSpace(model.spaces.currentID)
                }
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.top, 4)
            }
            .padding()
        }
        .preferredColorScheme(.dark)
        .task { await model.unlockPrivateTabs() }
    }
}

struct QueueControls: View {
    @Environment(BrowserModel.self) private var model
    var body: some View {
        let downloads = model.downloads
        VStack(spacing: 4) {
            Stepper("Simultaneous downloads · \(downloads.limit)", value: Binding(
                get: { downloads.limit }, set: { downloads.setLimit($0) }), in: 1...6)
            HStack {
                Button("Pause All") { downloads.pauseAll() }.disabled(downloads.held)
                Spacer()
                Button("Resume All") { downloads.resumeAll() }
            }.buttonStyle(.borderless).frame(minHeight: 44)

            if downloads.held { Text("Queue paused").font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct PrivateTransferControls: View {
    @Environment(BrowserModel.self) private var model
    var body: some View {
        let downloads = model.downloads
        if downloads.privatePausable || downloads.privateRetryCount > 0 {
            VStack(alignment: .leading) {
                if downloads.privatePausable {
                    Button(downloads.privateSuspended ? "Resume Private Transfers" : "Pause Private Transfers") {
                        downloads.togglePrivateTransfers()
                    }.frame(minHeight: 44)
                }
                if downloads.privateRetryCount > 0 {
                    Button("Retry Interrupted Private Download") {
                        downloads.retryPrivate()
                    }.frame(minHeight: 44)
                }
            }.buttonStyle(.borderless)
        }
    }
}
