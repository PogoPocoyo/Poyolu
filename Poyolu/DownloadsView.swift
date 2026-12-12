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

    var body: some View {
        let downloads = model.downloads
        NavigationStack {
            List {
                ForEach(downloads.list.records) { record in
                    row(record)
                        .swipeActions {
                            Button(role: .destructive) { downloads.remove(record.id) } label: {
                                Label("Delete", systemImage: "trash")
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
        }
    }

    @ViewBuilder
    private func row(_ record: DownloadRecord) -> some View {
        let downloads = model.downloads
        let fileURL = downloads.fileURL(for: record)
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
                        ProgressView(value: downloads.activeProgress[record.id] ?? 0)
                    case .finished:
                        if let folder = record.savedToFolder {
                            Text("Saved to \(folder)")
                        } else {
                            Text(ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file))
                        }
                    case .failed:
                        Text("Failed")
                    case .cancelled:
                        Text("Cancelled")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if record.state == .inProgress {
                Button { downloads.cancel(record.id) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel download")
            } else if let fileURL {
                ShareLink(item: fileURL) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Share \(record.filename)")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let fileURL { previewURL = fileURL } }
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
                Button("Switch to Normal Tabs") {
                    if let normal = model.tabs.tabs(in: .normal).last {
                        model.select(normal.id)
                    } else {
                        model.newTab(mode: .normal)
                    }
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
