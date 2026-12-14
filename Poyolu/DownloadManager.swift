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
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: Self.downloadsFolder.path)) ?? [])
        let name = DownloadNaming.unique(file.lastPathComponent, existing: existing)
        let destination = Self.downloadsFolder.appendingPathComponent(name)
        let moved = (try? FileManager.default.moveItem(at: file, to: destination)) != nil
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        guard moved else {
            list.update(id) { $0.state = .failed }
            save()
            return
        }
        finishNormalDownload(id, at: destination)
    }

    /// One finalization path for WebKit files and exported video.
    /// If the external folder can't be written, keep the completed local file.
    private func finishNormalDownload(_ id: UUID, at source: URL) {
        let fm = FileManager.default
        let bytes = (try? fm.attributesOfItem(atPath: source.path)[.size] as? Int64)
        var name = source.lastPathComponent
        var savedToFolder: String?
        if let folder = resolveCustomFolder() {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            let existing = Set((try? fm.contentsOfDirectory(atPath: folder.path)) ?? [])
            let dest = folder.appendingPathComponent(DownloadNaming.unique(name, existing: existing))
            if (try? fm.moveItem(at: source, to: dest)) != nil {
                name = dest.lastPathComponent
                savedToFolder = folder.lastPathComponent
            }
        }
        list.update(id) {
            $0.state = .finished
            $0.filename = name
            $0.relativePath = savedToFolder == nil ? source.lastPathComponent : nil
            $0.savedToFolder = savedToFolder
            if let bytes { $0.bytes = bytes }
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
                Task { @MainActor in self?.activeProgress[recordID] = value }
            }
        }
    }

    func cancel(_ id: UUID) {
        if let entry = downloads.values.first(where: { $0.1 == id }) {
            entry.0.cancel { _ in }
        }
        if streamModes.removeValue(forKey: id) != nil { streams.cancel(id) }
        list.update(id) { $0.state = .cancelled }
        activeProgress[id] = nil
        save()
    }

    func remove(_ id: UUID) {
        if let record = list.records.first(where: { $0.id == id }), record.savedToFolder == nil, let path = record.relativePath {
            try? FileManager.default.removeItem(at: Self.downloadsFolder.appendingPathComponent(path))
        }
        list.remove(id)
        save()
    }

    func clearFinished() {
        list.clearFinished()
        save()
    }

    func fileURL(for record: DownloadRecord) -> URL? {
        guard record.state == .finished, record.savedToFolder == nil, let path = record.relativePath else { return nil }
        let url = Self.downloadsFolder.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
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
        if stale, let refreshed = try? url.bookmarkData() {
            UserDefaults.standard.set(refreshed, forKey: bookmarkKey)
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
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: Self.downloadsFolder.path)) ?? [])
        let unique = DownloadNaming.unique(name, existing: existing)
        if let id = entry.1 {
            list.update(id) {
                $0.filename = unique
                $0.relativePath = unique
                $0.bytes = max(0, response.expectedContentLength)
            }
            save()
        }
        return Self.downloadsFolder.appendingPathComponent(unique)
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
        guard let path = list.records.first(where: { $0.id == id })?.relativePath else { return }
        finishNormalDownload(id, at: Self.downloadsFolder.appendingPathComponent(path))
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
        if let id = entry.1 {
            activeProgress[id] = nil
            list.update(id) { if $0.state != .cancelled { $0.state = .failed } }
            save()
        }
    }
}
