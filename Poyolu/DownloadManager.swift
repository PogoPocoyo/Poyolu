import Foundation
import Observation
import PoyoluCore
import UIKit
import WebKit

/// Runs WKDownloads. Normal downloads go to Poyolu's Downloads folder (visible
/// in the Files app under On My iPhone › Poyolu) or a folder the user chose,
/// and are listed in the Downloads panel. Private downloads only happen after
/// the user agrees, go to a temporary folder, are handed to the Files export
/// sheet, and are never listed.
@MainActor
@Observable
final class DownloadManager: NSObject {
    private(set) var list: DownloadList
    /// A finished Private download waiting for the user to choose where to save it.
    var pendingPrivateExport: PrivateExport?
    /// Display name of the user's default save folder, if one is set.
    private(set) var customFolderName: String?
    private(set) var activeProgress: [UUID: Double] = [:]

    struct PrivateExport: Identifiable {
        let id = UUID()
        let fileURL: URL
    }

    @ObservationIgnored private var downloads: [ObjectIdentifier: (WKDownload, UUID?, BrowsingMode, URL)] = [:]
    @ObservationIgnored private var normalDestinations: [ObjectIdentifier: URL] = [:]
    @ObservationIgnored private var privateDestinations: [ObjectIdentifier: URL] = [:]
    @ObservationIgnored private var progressObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    @ObservationIgnored private let stateStore: StateStore
    @ObservationIgnored private let bookmarkKey = "downloadFolderBookmark"
    @ObservationIgnored private let streams = StreamSaver()
    @ObservationIgnored private var streamModes: [UUID: BrowsingMode] = [:]

    nonisolated static var downloadsFolder: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Downloads", isDirectory: true)
    }

    nonisolated static var normalTempFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("NormalDownloads", isDirectory: true)
    }

    nonisolated static var privateTempFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PrivateDownloads", isDirectory: true)
    }

    init(stateStore: StateStore) {
        self.stateStore = stateStore
        var saved = stateStore.load(DownloadList.self, from: "downloads.json") ?? DownloadList()
        saved.markInterrupted()
        list = saved
        super.init()
        try? FileManager.default.createDirectory(at: Self.downloadsFolder, withIntermediateDirectories: true)
        // Leftover private files from a previous run are deleted.
        try? FileManager.default.removeItem(at: Self.privateTempFolder)
        try? FileManager.default.removeItem(at: Self.normalTempFolder)
        customFolderName = resolveCustomFolder()?.lastPathComponent
        streams.onProgress = { [weak self] id, value in
            guard let self, self.streamModes[id] == .normal else { return }
            self.activeProgress[id] = value
        }
        streams.onFinish = { [weak self] id, file in self?.streamFinished(id, file: file) }
    }

    // MARK: - Video streams

    /// Saves a stream (HLS) as one video file at the bit rate given (the
    /// highest the stream offers).
    func startStream(_ url: URL, bitrate: Int, title: String, cookies: [HTTPCookie], headers: [String: String],
                     mode: BrowsingMode) {
        let id = UUID()
        streamModes[id] = mode
        if mode == .normal {
            list.add(DownloadRecord(id: id, filename: DownloadNamingForVideo.base(title) + ".mp4", sourceURL: url,
                                    startedAt: Date()), mode: .normal)
            activeProgress[id] = 0
            save()
        }
        streams.start(url: url, bitrate: bitrate, title: title, cookies: cookies, headers: headers, id: id)
    }

    private func streamFinished(_ id: UUID, file: URL?) {
        guard let mode = streamModes.removeValue(forKey: id) else {
            if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            return
        }
        activeProgress[id] = nil
        if mode == .private {
            if let file { pendingPrivateExport = PrivateExport(fileURL: file) }
            return
        }
        guard let file else {
            list.update(id) { if $0.state != .cancelled { $0.state = .failed } }
            save()
            return
        }
        finishNormal(id, stagingFile: file)
    }

    private func finishNormal(_ id: UUID, stagingFile: URL) {
        defer { try? FileManager.default.removeItem(at: stagingFile.deletingLastPathComponent()) }
        guard list.records.contains(where: { $0.id == id && $0.state == .inProgress }) else { return }
        let folder = resolveCustomFolder()
        let scoped = folder?.startAccessingSecurityScopedResource() ?? false
        defer { if scoped { folder?.stopAccessingSecurityScopedResource() } }
        let bookmark = folder == nil ? nil : UserDefaults.standard.data(forKey: bookmarkKey)
        do {
            let result = try DownloadPlacement.move(stagingFile, named: stagingFile.lastPathComponent,
                                                    localFolder: Self.downloadsFolder,
                                                    preferredFolder: bookmark == nil ? nil : folder)
            let size = (try? result.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            list.update(id) {
                $0.state = .finished
                $0.filename = result.url.lastPathComponent
                $0.relativePath = result.url.lastPathComponent
                $0.bytes = Int64(size)
                $0.savedToFolder = result.usedPreferredFolder ? folder?.lastPathComponent : nil
                $0.externalFolderBookmark = result.usedPreferredFolder ? bookmark : nil
            }
        } catch {
            list.update(id) { $0.state = .failed }
        }
        save()
    }

    func start(_ download: WKDownload, mode: BrowsingMode) {
        download.delegate = self
        let source = download.originalRequest?.url ?? URL(string: "about:blank")!
        var recordID: UUID?
        if mode == .normal {
            let record = DownloadRecord(filename: source.lastPathComponent, sourceURL: source, startedAt: Date())
            list.add(record, mode: .normal)
            recordID = record.id
            save()
        }
        let key = ObjectIdentifier(download)
        downloads[key] = (download, recordID, mode, source)
        if let recordID {
            progressObservations[key] = download.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                let value = progress.fractionCompleted
                Task { @MainActor in
                    guard let self, self.list.records.contains(where: {
                        $0.id == recordID && $0.state == .inProgress
                    }) else { return }
                    self.activeProgress[recordID] = value
                }
            }
        }
    }

    func cancel(_ id: UUID) {
        guard list.records.contains(where: { $0.id == id && $0.state == .inProgress }) else { return }
        list.update(id) { $0.state = .cancelled }
        activeProgress[id] = nil
        if let (key, entry) = downloads.first(where: { $0.value.1 == id }) {
            downloads.removeValue(forKey: key)
            progressObservations[key] = nil
            let staging = normalDestinations.removeValue(forKey: key)
            entry.0.cancel { _ in
                if let staging { try? FileManager.default.removeItem(at: staging.deletingLastPathComponent()) }
            }
        }
        if streamModes.removeValue(forKey: id) != nil { streams.cancel(id) }
        save()
    }

    func removeEntry(_ id: UUID) {
        guard list.records.contains(where: { $0.id == id && $0.state != .inProgress }) else { return }
        list.remove(id)
        save()
    }

    func deleteFile(_ id: UUID) -> Bool {
        guard let record = list.records.first(where: { $0.id == id }),
              let file = previewFile(for: record) else { return false }
        var deleted = false
        if file.isExternal {
            var error: NSError?
            NSFileCoordinator().coordinate(writingItemAt: file.url, options: .forDeleting, error: &error) { url in
                do { try FileManager.default.removeItem(at: url); deleted = true }
                catch {}
            }
        } else {
            do { try FileManager.default.removeItem(at: file.url); deleted = true }
            catch {}
        }
        guard deleted else { return false }
        removeEntry(id)
        return true
    }

    func clearFinished() {
        list.clearFinished()
        save()
    }

    /// Holds the folder's file-provider access until Quick Look closes.
    final class FileAccess {
        let url: URL
        let isExternal: Bool
        private let scopedFolder: URL?

        init(url: URL, isExternal: Bool, scopedFolder: URL?) {
            self.url = url
            self.isExternal = isExternal
            self.scopedFolder = scopedFolder
        }

        deinit { scopedFolder?.stopAccessingSecurityScopedResource() }
    }

    func previewFile(for record: DownloadRecord) -> FileAccess? {
        guard record.state == .finished, let name = record.relativePath,
              !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\") else { return nil }
        // Legacy external records kept the old local filename and only a
        // folder label. Never guess which external file they describe.
        var folder = Self.downloadsFolder
        var stale = false
        if record.savedToFolder != nil {
            guard let data = record.externalFolderBookmark,
                  let external = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil,
                                          bookmarkDataIsStale: &stale) else { return nil }
            folder = external
        }
        let external = record.savedToFolder != nil
        let scope = external && folder.startAccessingSecurityScopedResource() ? folder : nil
        let url = folder.appendingPathComponent(name, isDirectory: false)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            scope?.stopAccessingSecurityScopedResource()
            return nil
        }
        return FileAccess(url: url, isExternal: external, scopedFolder: scope)
    }

    /// Called after the Files export sheet closes, whatever the user chose.
    func finishPrivateExport() {
        if let pending = pendingPrivateExport {
            try? FileManager.default.removeItem(at: pending.fileURL.deletingLastPathComponent())
        }
        pendingPrivateExport = nil
    }

    // MARK: - Default folder

    func setCustomFolder(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: bookmarkKey)
            customFolderName = url.lastPathComponent
        }
    }

    func clearCustomFolder() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        customFolderName = nil
    }

    private func resolveCustomFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return nil
        }
        if stale {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let refreshed = try? url.bookmarkData() {
                UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
            }
        }
        return url
    }

    private func save() {
        try? stateStore.save(list, to: "downloads.json")
    }
}

extension DownloadManager: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard let entry = downloads[ObjectIdentifier(download)] else { return nil }
        let name = DownloadNaming.sanitize(suggestedFilename, fallbackURL: response.url)
        if entry.2 == .private {
            let folder = Self.privateTempFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(name)
            privateDestinations[ObjectIdentifier(download)] = destination
            return destination
        }
        let key = ObjectIdentifier(download)
        let folder = Self.normalTempFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return nil }
        let destination = folder.appendingPathComponent(name)
        normalDestinations[key] = destination
        if let id = entry.1 {
            list.update(id) {
                $0.filename = name
                $0.bytes = max(0, response.expectedContentLength)
            }
            save()
        }
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        guard let entry = downloads.removeValue(forKey: key) else { return }
        progressObservations[key] = nil
        if entry.2 == .private {
            // Hand the file to the Files export sheet; it's deleted afterwards.
            if let destination = privateDestinations.removeValue(forKey: key) {
                pendingPrivateExport = PrivateExport(fileURL: destination)
            }
            return
        }
        guard let id = entry.1 else { return }
        activeProgress[id] = nil
        guard let staging = normalDestinations.removeValue(forKey: key) else {
            list.update(id) { $0.state = .failed }
            save()
            return
        }
        finishNormal(id, stagingFile: staging)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        guard let entry = downloads.removeValue(forKey: key) else { return }
        progressObservations[key] = nil
        if entry.2 == .private {
            if let destination = privateDestinations.removeValue(forKey: key) {
                try? FileManager.default.removeItem(at: destination.deletingLastPathComponent())
            }
            return
        }
        if let staging = normalDestinations.removeValue(forKey: key) {
            try? FileManager.default.removeItem(at: staging.deletingLastPathComponent())
        }
        if let id = entry.1 {
            activeProgress[id] = nil
            list.update(id) { if $0.state != .cancelled { $0.state = .failed } }
            save()
        }
    }
}
