import Foundation
import Observation
import PoyoluCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class DesktopMirrorStore {
    private static let folderKey = "desktopMirror.folder.v1"
    private(set) var connected = UserDefaults.standard.data(forKey: DesktopMirrorStore.folderKey) != nil
    private(set) var snapshot: DesktopMirror?
    private(set) var error: String?
    private(set) var loading = false
    @ObservationIgnored private var generation = UUID()

    func connect(_ folder: URL) async {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            UserDefaults.standard.set(bookmark, forKey: Self.folderKey)
            snapshot = nil
            connected = true
            await refresh(restart: true)
        } catch {
            self.error = "Couldn’t connect to that folder. Pick it again in Files."
        }
    }

    func disconnect() {
        generation = UUID()
        UserDefaults.standard.removeObject(forKey: Self.folderKey)
        connected = false
        snapshot = nil
        error = nil
        loading = false
    }

    func refresh(restart: Bool = false) async {
        guard !loading || restart,
              let bookmark = UserDefaults.standard.data(forKey: Self.folderKey) else { return }
        let request = UUID()
        generation = request
        loading = true
        error = nil
        let result = await Task.detached(priority: .utility) { Self.load(bookmark) }.value
        guard generation == request else { return }
        loading = false
        switch result {
        case .loaded(let mirror): snapshot = mirror
        case .noFile: error = "No snapshot found. Export from Zen and put the JSON file in this folder."
        case .stale: error = "Folder access expired. Choose the folder again."
        case .invalid: error = "Couldn’t read the snapshot. Check the file is available and export it again."
        }
    }

    private enum Load: Sendable { case loaded(DesktopMirror), stale, noFile, invalid }

    private nonisolated static func load(_ bookmark: Data) -> Load {
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [],
                                    relativeTo: nil, bookmarkDataIsStale: &stale), !stale else { return .stale }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let file = folder.appendingPathComponent(DesktopMirror.filename, isDirectory: false)
        var result: Load = .invalid
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordinationError) { url in
            do {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { return }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: DesktopMirror.maxBytes + 1) ?? Data()
                result = .loaded(try DesktopMirror.parse(data))
            } catch let error as NSError {
                if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                    result = .noFile
                }
            }
        }
        if let coordinationError, coordinationError.domain == NSCocoaErrorDomain,
           coordinationError.code == NSFileReadNoSuchFileError { return .noFile }
        return result
    }
}

struct DesktopMirrorView: View {
    @Environment(DesktopMirrorStore.self) private var mirror
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var pickerError = false
    let open: (URL) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button(mirror.connected ? "Change Snapshot Folder" : "Choose Snapshot Folder") { picking = true }
                    if mirror.loading { ProgressView("Reading desktop tabs…") }
                    if mirror.connected {
                        Button("Refresh") { Task { await mirror.refresh() } }.disabled(mirror.loading)
                        Button("Disconnect Folder", role: .destructive) { mirror.disconnect() }
                    }
                    if let error = mirror.error { Text(error).foregroundStyle(.secondary) }
                    if let snapshot = mirror.snapshot {
                        LabeledContent("Desktop snapshot", value: snapshot.capturedAt.formatted(date: .abbreviated, time: .shortened))
                    }
                } footer: {
                    Text("Choose the Files folder containing poyolu-zen-tabs.json from the Poyolu desktop exporter. Nothing is sent back to Zen, and tabs only open when tapped.")
                }
                if let snapshot = mirror.snapshot {
                    if snapshot.groups.allSatisfy({ $0.tabs.isEmpty }) {
                        Text("No web tabs in this desktop snapshot.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(snapshot.groups.enumerated()), id: \.offset) { _, group in
                        if !group.tabs.isEmpty {
                            Section(group.name) {
                                ForEach(Array(group.tabs.enumerated()), id: \.offset) { _, tab in
                                    SyncedTabRow(title: tab.title.isEmpty ? (tab.url.host ?? "Untitled") : tab.title,
                                                 url: tab.url.absoluteString, detail: nil) { _ in
                                        open(tab.url)
                                        dismiss()
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .refreshable { await mirror.refresh() }
            .navigationTitle("Desktop Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { SheetDoneButton { dismiss() } }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let folder): Task { await mirror.connect(folder) }
                case .failure: pickerError = true
                }
            }
            .alert("Folder unavailable", isPresented: $pickerError) {
                Button("OK", role: .cancel) {}
            } message: { Text("Choose a folder in Files that Poyolu can read.") }
            .task { await mirror.refresh() }
        }
    }
}
