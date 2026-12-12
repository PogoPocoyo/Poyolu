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

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .scaledFont(44, relativeTo: .largeTitle)
                    .foregroundStyle(.purple)
                Text("Private Tabs Locked")
                    .font(.title3.weight(.semibold))
                Button {
                    Task { await model.unlockPrivateTabs() }
                } label: {
                    Text("Unlock").frame(minWidth: 160)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                Button("Switch to Normal Tabs") {
                    if let normal = model.tabs.tabs(in: .normal).last {
                        model.select(normal.id)
                    } else {
                        model.newTab(mode: .normal)
                    }
                }
            }
            .padding()
        }
        .task { await model.unlockPrivateTabs() }
    }
}
