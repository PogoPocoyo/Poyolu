import LocalAuthentication
import PoyoluCore
import QuickLook
import SwiftUI

/// The Downloads panel (normal-mode downloads only).
struct DownloadsView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Set when shown inside the Library, which closes as a whole.
    var onDone: (() -> Void)? = nil
    @State private var previewURL: URL?
    @State private var previewAccess: DownloadManager.FileAccess?
    @State private var pendingFileDeletion: DownloadRecord?

    var body: some View {
        let downloads = model.downloads
        NavigationStack {
            List {
                if !downloads.list.records.isEmpty {
                    Section {
                        QueueControls()
                    } footer: {
                        Text(downloads.held ? "Queue paused. Transfers that cannot pause may finish." :
                            "Up to two queued files per host. Websites can start their own transfers.")
                    }
                }
                ForEach(downloads.list.records) { record in
                    row(record)
                        .swipeActions(allowsFullSwipe: false) {
                            if record.state != .inProgress {
                                Button { downloads.removeEntry(record.id) } label: {
                                    Label("Remove from List", systemImage: "minus.circle")
                                }
                                if record.state == .finished,
                                   record.savedToFolder == nil || record.externalFolderBookmark != nil {
                                    Button(role: .destructive) { pendingFileDeletion = record } label: {
                                        Label("Delete File…", systemImage: "trash")
                                    }
                                }
                            }
                        }
                }
            }
            .overlay {
                if downloads.list.records.isEmpty {
                    ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                           description: Text("Files you download in normal tabs appear here. Private downloads are never listed."))
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(downloads.customFolderName.map { "New downloads are saved to “\($0)”." }
                     ?? "Downloads are saved in Files › On My iPhone › Poyolu › Downloads.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .navigationTitle("Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear") { downloads.clearFinished() }
                        .disabled(!downloads.list.records.contains { $0.state != .inProgress })
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetDoneButton { if let onDone { onDone() } else { dismiss() } }
                }
            }
            .quickLookPreview($previewURL)
            .onChange(of: previewURL) { _, url in if url == nil { previewAccess = nil } }
            .confirmationDialog("Delete downloaded file?",
                                isPresented: Binding(get: { pendingFileDeletion != nil },
                                                     set: { if !$0 { pendingFileDeletion = nil } }),
                                titleVisibility: .visible, presenting: pendingFileDeletion) { record in
                Button("Delete File", role: .destructive) {
                    if !downloads.deleteFile(record.id) { model.showToast("Couldn’t delete the file. Check Files.") }
                    pendingFileDeletion = nil
                }
                Button("Cancel", role: .cancel) {}
            } message: { record in
                Text("“\(record.filename)” will be deleted from storage, not just removed from the list.")
            }
        }
    }

    @ViewBuilder
    private func row(_ record: DownloadRecord) -> some View {
        let downloads = model.downloads
        let localURL = record.savedToFolder == nil ? downloads.previewFile(for: record)?.url : nil
        HStack(spacing: 12) {
            Image(systemName: icon(for: record))
                .font(.title2)
                .foregroundStyle(record.state == .failed ? Color.red : Color.accentColor)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(record.filename).lineLimit(1)
                Group {
                    switch record.state {
                    case .inProgress:
                        TransferStatus(record: record)
                    case .finished:
                        if let folder = record.savedToFolder {
                            Text("Saved to \(folder)")
                        } else {
                            Text(ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file))
                        }
                    case .failed:
                        Text(record.reason ?? "Failed")
                    case .cancelled:
                        Text("Cancelled")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if record.state == .inProgress || (record.state == .failed && downloads.canRetry(record)) {
                TransferActions(record: record)
            } else if let localURL {
                ShareLink(item: localURL) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Share \(record.filename)")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard record.state == .finished else { return }
            if let file = downloads.previewFile(for: record) {
                previewAccess = file
                previewURL = file.url
            } else {
                model.showToast("File unavailable. Check Files.")
            }
        }
    }

    private func icon(for record: DownloadRecord) -> String {
        switch record.state {
        case .inProgress: return "arrow.down.circle"
        case .finished: return "doc"
        case .failed: return "exclamationmark.circle"
        case .cancelled: return "xmark.circle"
        }
    }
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

struct TransferStatus: View {
    @Environment(BrowserModel.self) private var model
    let record: DownloadRecord
    var body: some View {
        let downloads = model.downloads
        switch record.transfer {
        case .paused: Text(record.reason ?? "Paused")
        case .pausing: Text("Pausing…")
        case .queued: Text((record.priority ?? 0) < 0 ? "Queued · Priority" : "Queued")
        case .waiting:
            if let date = record.retryAt {
                Text("Retry \(record.attempts ?? 1) of 3 at \(date.formatted(date: .omitted, time: .standard))")
            }
        default:
            if let progress = downloads.activeProgress[record.id] { ProgressView(value: progress) }
            Text(downloads.details[record.id] ?? "Downloading…").monospacedDigit()
        }

    }
}

struct TransferActions: View {
    @Environment(BrowserModel.self) private var model
    let record: DownloadRecord
    var body: some View {
        let downloads = model.downloads
        Menu {
            if downloads.canPause(record) {
                Button("Pause", systemImage: "pause") { downloads.pause(record.id) }
            }
            if record.transfer == .queued {
                Button("Download Next", systemImage: "arrow.up") { downloads.prioritize(record.id) }
            }
            if record.transfer == .paused || record.state == .failed {
                if downloads.canRetry(record) {
                    Button(record.state == .failed ? "Retry" : "Resume", systemImage: "play") {
                        downloads.retry(record)
                    }
                    if record.engine == .direct || (record.engine == .web && record.sourceURL != nil) {
                        Button("Restart from Beginning", systemImage: "arrow.clockwise") {
                            downloads.retry(record, reset: true)
                        }
                    }
                }
            }
            if record.state == .inProgress {
                Button("Cancel Download", systemImage: "xmark", role: .destructive) { downloads.cancel(record.id) }
            }
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
        }.accessibilityLabel("Manage \(record.filename)")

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
