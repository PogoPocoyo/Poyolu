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
    private(set) var placing = Set<UUID>()
    // Serialize collision checks and cross-volume copies off the main actor.
    private static let placementQueue = DispatchQueue(label: "Poyolu.download-placement", qos: .utility)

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

    private final class Origin {
        weak var view: WKWebView?
        init(_ view: WKWebView) { self.view = view }
    }
    @ObservationIgnored private var origins = [UUID: Origin]()
    @ObservationIgnored private var resumeTokens = [UUID: Data]()
    @ObservationIgnored private var retainedDestinations = [UUID: URL]()
    @ObservationIgnored private var volatileURLs = [UUID: URL]()
    @ObservationIgnored private var active = [UUID: String]()
    @ObservationIgnored private var reconcilingStreams = true
    @ObservationIgnored private var attempts = [UUID: UUID]()
    @ObservationIgnored private var direct = [UUID: PublicTransfer]()
    @ObservationIgnored private var restarts = Set<UUID>()
    @ObservationIgnored private var wakeups = [UUID: Task<Void, Never>]()
    @ObservationIgnored private var samples = [UUID: TransferSample]()
    private struct TransferSample {
        let time: Double
        let bytes: Int64
        let total: Int64
        let rate: Double
        let intervals: Int
    }

    // WebKit may report progress once per network chunk. Coalesce before
    // crossing to the main actor and reject late events from old attempts.
    private final class ProgressGate: @unchecked Sendable {
        private let lock = NSLock()
        private var last = 0.0
        func accept() -> Bool {
            lock.withLock {
                let now = ProcessInfo.processInfo.systemUptime
                guard now - last >= 0.4 else { return false }
                last = now
                return true
            }
        }
    }
    @ObservationIgnored private var privateExports = [PrivateExport]()
    struct Readout: Equatable {
        let size: String
        let status: String
        let sampledAt: TimeInterval
    }
    private(set) var details = [UUID: Readout]()
    private(set) var held = UserDefaults.standard.bool(forKey: "poyolu.queue.held")
    private(set) var limit = min(6, max(1, UserDefaults.standard.object(forKey: "poyolu.queue.limit") as? Int ?? 3))

    private static func folder(_ id: UUID) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("Transfers", isDirectory: true)
            .appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private func record(_ id: UUID) -> DownloadRecord? { list.records.first { $0.id == id } }
    private func source(_ item: DownloadRecord) -> URL? { volatileURLs[item.id] ?? item.sourceURL }
    private func host(_ item: DownloadRecord) -> String { source(item)?.host?.lowercased() ?? "" }
    private func release(_ id: UUID) {
        attempts[id] = nil
        if let sample = samples[id], record(id)?.state == .inProgress {
            list.update(id) {
                $0.receivedBytes = sample.bytes
                $0.expectedBytes = sample.total > 0 ? sample.total : nil
            }
        }
        active[id] = nil
        samples[id] = nil
        details[id] = nil
        activeProgress[id] = nil
    }
    private func discard(_ id: UUID) {
        origins[id] = nil
        resumeTokens[id] = nil
        volatileURLs[id] = nil
        restarts.remove(id)
        wakeups.removeValue(forKey: id)?.cancel()
        if let file = retainedDestinations.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
        }
        if direct[id] == nil { try? FileManager.default.removeItem(at: Self.folder(id)) }
        try? FileManager.default.removeItem(at: Self.normalTempFolder.appendingPathComponent(id.uuidString))
    }
    private func enqueue(_ url: URL, name: String, stream: Int? = nil) {
        var item = DownloadRecord(filename: name, sourceURL: DownloadPolicy.durableURL(url), startedAt: Date())
        item.engine = stream == nil ? .direct : .stream
        item.bitrate = stream
        item.transfer = .queued
        volatileURLs[item.id] = url
        list.add(item, mode: .normal)
        save()
        pump()
    }

    func publicFile(_ url: URL) {
        guard DownloadPolicy.durableURL(url) != nil else { return }
        enqueue(url, name: DownloadNaming.sanitize(nil, fallbackURL: url))
    }

    func setLimit(_ value: Int) {
        limit = min(6, max(1, value))
        UserDefaults.standard.set(limit, forKey: "poyolu.queue.limit")
        pump()
    }

    func prioritize(_ id: UUID) {
        let first = list.records.compactMap(\.priority).min() ?? 0
        list.update(id) { $0.priority = min(first, 0) - 1 }
        save()
        pump()
    }

    func pauseAll() {
        held = true
        UserDefaults.standard.set(true, forKey: "poyolu.queue.held")
        for item in list.records where item.transfer == .running && canPause(item) { pause(item.id) }
    }

    func resumeAll() {
        held = false
        UserDefaults.standard.set(false, forKey: "poyolu.queue.held")
        for item in list.records where item.transfer == .paused && canRetry(item) {
            if item.engine == .web, origins[item.id]?.view == nil, item.sourceURL != nil {
                list.update(item.id) { $0.engine = .direct }
                restarts.insert(item.id)
                resumeTokens[item.id] = nil
            }
            list.update(item.id) { $0.transfer = .queued }
        }
        save()
        pump()
    }

    func canPause(_ item: DownloadRecord) -> Bool {
        guard !placing.contains(item.id) else { return false }
        if item.transfer == .queued || item.transfer == .waiting { return true }
        guard item.transfer == .running else { return false }
        switch item.engine {
        case .direct: return true
        case .stream: return streams.canSuspend(item.id)
        case .web: return origins[item.id]?.view != nil && item.sourceURL != nil && normalDestinations.values.contains { $0.deletingLastPathComponent().lastPathComponent == item.id.uuidString }
        default: return false
        }
    }

    func canRetry(_ item: DownloadRecord) -> Bool {
        guard item.engine != nil else { return false }
        if item.engine == .web { return item.sourceURL != nil || (origins[item.id]?.view != nil && resumeTokens[item.id] != nil) }
        return source(item) != nil
    }

    func pause(_ id: UUID) {
        guard let item = record(id), canPause(item) else { return }
        wakeups.removeValue(forKey: id)?.cancel()
        list.update(id) { $0.transfer = .paused }
        if let transfer = direct[id] {
            list.update(id) { $0.transfer = .pausing }
            transfer.cancel()
        } else if item.transfer == .running, item.engine == .stream {
            streams.suspend(id, true)
            release(id)
        } else if let (key, entry) = downloads.first(where: { $0.value.1 == id }) {
            downloads[key] = nil
            progressObservations[key] = nil
            retainedDestinations[id] = normalDestinations.removeValue(forKey: key)
            list.update(id) { $0.transfer = .pausing }
            entry.0.cancel { [weak self] data in
                guard let self, self.record(id)?.transfer == .pausing else { return }
                self.resumeTokens[id] = data
                self.release(id)
                self.list.update(id) { $0.transfer = .paused; $0.reason = data == nil ? "Resume will restart this file" : nil }
                self.save()
                self.pump()
            }
        }
        save()
        pump()
    }

    func retry(_ item: DownloadRecord, reset: Bool = false) {
        let id = item.id
        guard record(id) == item, canRetry(item), active[id] == nil, !placing.contains(id),
              item.state == .failed || item.transfer == .paused else { return }
        if item.engine == .web, origins[id]?.view == nil, item.sourceURL != nil {
            // Relaunch loses the WebKit token. Only a safe public GET can restart.
            list.update(id) { $0.engine = .direct }
            origins[id] = nil
            resumeTokens[id] = nil
        }
        if reset {
            resumeTokens[id] = nil
            if item.engine == .direct || record(id)?.engine == .direct { restarts.insert(id) }
        }
        list.update(id) {
            $0.state = .inProgress; $0.transfer = .queued; $0.attempts = 0; $0.reason = nil
            $0.retryAt = nil
            $0.recovery = nil
        }
        save()
        pump()
    }

    private func wake(_ id: UUID, at date: Date) {
        wakeups[id]?.cancel()
        wakeups[id] = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow))) } catch { return }
            guard let self, self.record(id)?.transfer == .waiting else { return }
            self.wakeups[id] = nil
            self.list.update(id) { $0.transfer = .queued; $0.retryAt = nil }
            self.pump()
        }
    }

    private func failed(_ id: UUID, status: Int? = nil, code: Int? = nil, after: String? = nil) {
        release(id)
        guard let item = record(id), item.state == .inProgress else { return }
        let attempts = item.attempts ?? 0
        if canRetry(item), (item.engine != .web || origins[id]?.view != nil), let delay = DownloadPolicy.delay(attempt: attempts, status: status, networkCode: code, retryAfter: after) {
            let date = Date().addingTimeInterval(delay + Double.random(in: 0...0.5))
            list.update(id) { $0.transfer = .waiting; $0.retryAt = date; $0.attempts = attempts + 1 }
            wake(id, at: date)
        } else {
            let expires = [401,403,404,410].contains(status ?? 0) || !canRetry(item)
            list.update(id) {
                $0.transfer = nil; $0.state = .failed
                $0.reason = expires ? "Open the website for a fresh link" : "Transfer interrupted"
            }
        }
        save()
        pump()
    }

    private func pump() {
        guard !held, !reconcilingStreams else { return }
        while let id = DownloadPolicy.next(list.records, active: active, limit: limit, host: host),
              let item = record(id) {
            guard let url = source(item), let engine = item.engine else {
                list.update(id) { $0.state = .failed; $0.transfer = nil }
                save(); continue
            }
            active[id] = host(item)
            let attempt = UUID()
            attempts[id] = attempt
            list.update(id) {
                $0.transfer = .running
                $0.reason = nil
                $0.recovery = nil
            }
            save()
            switch engine {
            case .stream:
                if streamModes[id] != nil { streams.suspend(id, false) }
                else {
                    streamModes[id] = .normal
                    streams.start(url: url, bitrate: item.bitrate ?? 0, title: (item.filename as NSString).deletingPathExtension, id: id)
                }
            case .web:
                guard let view = origins[id]?.view else { failed(id); return }
                let adopt: @MainActor @Sendable (WKDownload) -> Void = { [weak self] download in
                    guard let self, self.attempts[id] == attempt, self.record(id)?.transfer == .running else { download.cancel(nil); return }
                    self.attach(download, id: id, mode: .normal, source: url)
                }
                if let data = resumeTokens.removeValue(forKey: id) {
                    view.resumeDownload(fromResumeData: data, completionHandler: adopt)
                } else {
                    guard item.sourceURL != nil else { failed(id); return }
                    list.update(id) { $0.recovery = .restarted; $0.receivedBytes = nil }
                    if let file = retainedDestinations.removeValue(forKey: id) {
                        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                    }
                    view.startDownload(using: URLRequest(url: url), completionHandler: adopt)
                }
            case .direct:
                let transfer = PublicTransfer(url: url, folder: Self.folder(id), recovery: { [weak self] result in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.attempts[id] == attempt else { return }
                        self.list.update(id) {
                            $0.recovery = result
                            if result == .restarted { $0.receivedBytes = nil }
                        }
                    }
                }, progress: { [weak self] bytes, size in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.attempts[id] == attempt else { return }
                        self.measure(id, bytes, size)
                    }
                }, done: { [weak self] outcome in
                    DispatchQueue.main.async { [weak self] in self?.completed(id, outcome) }
                })
                direct[id] = transfer
                transfer.start(reset: restarts.remove(id) != nil)
            }
        }
    }

    private func completed(_ id: UUID, _ outcome: PublicTransfer.Outcome) {
        direct[id] = nil
        release(id)
        guard let item = record(id), item.state == .inProgress else {
            discard(id); pump(); return
        }
        // A completion already delivered before Pause wins the race.
        switch outcome {
        case .complete(let file):
            finishNormal(id, stagingFile: file)
        case _ where item.transfer == .pausing:
            list.update(id) { $0.transfer = .paused }
            save(); pump()
        case .restart:
            restarts.insert(id)
            list.update(id) { $0.transfer = .queued }
            save(); pump()
        case let .failed(status, code, after):
            failed(id, status: status, code: code, after: after)
        }
    }

    private func measure(_ id: UUID, _ bytes: Int64, _ total: Int64) {
        guard active[id] != nil, bytes >= 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let previous = samples[id]
        let elapsed = now - (previous?.time ?? now)
        let advancing = previous.map { bytes > $0.bytes && elapsed <= 5 } ?? false
        if previous != nil, elapsed < 0.4, bytes != total {
            // Retain the latest byte count on cancellation without redrawing.
            if record(id)?.transfer == .pausing {
                samples[id] = TransferSample(time: now, bytes: bytes, total: total, rate: 0, intervals: 0)
            }
            return
        }
        let instant = advancing ? Double(bytes - (previous?.bytes ?? bytes)) / max(0.001, elapsed) : 0
        let prior = previous?.rate ?? 0
        let rate = advancing && prior > 0 ? prior * 0.7 + instant * 0.3 : instant
        let intervals = advancing ? (previous?.intervals ?? 0) + 1 : 0
        samples[id] = TransferSample(time: now, bytes: bytes, total: total, rate: rate, intervals: intervals)
        let format = { (n: Int64) in ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
        var parts = [total > 0 ? "\(format(bytes)) of \(format(total))" : format(bytes)]
        if rate >= 1 { parts.append(format(Int64(min(rate, 1e15))) + "/s") }
        activeProgress[id] = total > 0 ? min(1, Double(bytes) / Double(total)) : nil
        if intervals >= 3, rate >= 1, total > bytes {
            let estimate = ceil(Double(total - bytes) / rate)
            if estimate < 86400 {
                let seconds = Int(estimate)
                parts.append(seconds < 60 ? "~\(seconds)s left" : "~\(seconds / 60)m \(seconds % 60)s left")
            }
        }
        details[id] = Readout(size: parts[0], status: parts.joined(separator: " · "), sampledAt: now)
    }

    // Private transfers have no history. Expose only anonymous session controls
    // when the provider offers actual suspension or a WebKit resume token.
    private(set) var privateSuspended = false
    private(set) var privateRetryCount = 0
    private(set) var privatePausable = false
    @ObservationIgnored private var privateViews: [ObjectIdentifier: Origin] = [:]
    @ObservationIgnored private var privateRetries: [(Data, Origin, URL?)] = []
    @ObservationIgnored private var privateEpoch = UUID()

    private func updatePrivateControls() {
        privateRetryCount = privateRetries.count
        privatePausable = streamModes.contains(where: { $0.value == .private && streams.canSuspend($0.key) }) ||
            downloads.values.contains { $0.2 == .private && $0.0.progress.isPausable }
        if !privatePausable { privateSuspended = false }
    }

    func togglePrivateTransfers() {
        let pause = !privateSuspended
        for (id, mode) in streamModes where mode == .private && streams.canSuspend(id) {
            streams.suspend(id, pause)
        }
        for entry in downloads.values where entry.2 == .private && entry.0.progress.isPausable {
            if pause { entry.0.progress.pause() } else { entry.0.progress.resume() }
        }
        privateSuspended = pause
    }

    func retryPrivate() {
        let epoch = privateEpoch
        guard !privateRetries.isEmpty else { return }
        let (data, origin, path) = privateRetries.removeFirst()
        updatePrivateControls()
        guard let view = origin.view else {
            if let path { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
            return
        }
        view.resumeDownload(fromResumeData: data) { [weak self] download in
            guard let self, self.privateEpoch == epoch else { download.cancel(nil); return }
            let key = ObjectIdentifier(download)
            self.privateDestinations[key] = path
            self.privateViews[key] = origin
            self.attach(download, id: nil, mode: .private, source: URL(string: "about:blank")!)
        }
    }

    private func exportPrivate(_ file: URL) {
        let export = PrivateExport(fileURL: file)
        if pendingPrivateExport == nil { pendingPrivateExport = export }
        else { privateExports.append(export) }
    }

    func endPrivateSession() {
        privateEpoch = UUID()
        privateViews.removeAll()
        for (_, _, path) in privateRetries {
            if let path { try? FileManager.default.removeItem(at: path.deletingLastPathComponent()) }
        }
        privateRetries.removeAll()
        defer { updatePrivateControls() }
        for (key, entry) in downloads where entry.2 == .private {
            downloads[key] = nil
            entry.0.cancel(nil)
            if let file = privateDestinations.removeValue(forKey: key) {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            }
        }
        for (id, mode) in streamModes where mode == .private {
            streamModes[id] = nil
            streams.cancel(id)
        }
        for export in privateExports { try? FileManager.default.removeItem(at: export.fileURL.deletingLastPathComponent()) }
        privateExports.removeAll()
        finishPrivateExport()
    }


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
        // Keep unfinished normal transfers. Never persist WebKit's opaque tokens.
        for item in list.records where item.state == .inProgress {
            if item.engine == .web {
                list.update(item.id) {
                    $0.state = .failed; $0.transfer = nil
                    $0.reason = "Restart from the website or retry a public file"
                }
            } else if item.transfer == .waiting { wake(item.id, at: item.retryAt ?? Date()) }
        }
        customFolderName = resolveCustomFolder()?.lastPathComponent
        streams.onProgress = { [weak self] id, value in
            guard let self, self.streamModes[id] == .normal else { return }
            self.activeProgress[id] = value
        }
        streams.onFinish = { [weak self] id, file in self?.streamFinished(id, file: file) }
        let recoverable = list.records.filter { $0.engine == .stream && $0.state == .inProgress }
        streams.reconcile(recoverable) { [weak self] restored in
            guard let self else { return }
            self.reconcilingStreams = false
            for id in restored {
                guard let item = self.record(id), item.state == .inProgress else { self.streams.cancel(id); continue }
                self.streamModes[id] = .normal
                if item.transfer != .queued {
                    self.list.update(id) { $0.transfer = .paused; $0.reason = nil }
                }
            }
            self.pump()
        }
    }

    // MARK: - Video streams

    /// Saves a stream (HLS) as one video file at the bit rate given (the
    /// highest the stream offers).
    func startStream(_ url: URL, bitrate: Int, title: String, mode: BrowsingMode) {
        if mode == .normal {
            enqueue(url, name: DownloadNamingForVideo.base(title) + ".mp4", stream: bitrate)
        } else {
            let id = UUID()
            streamModes[id] = mode
            streams.start(url: url, bitrate: bitrate, title: "Video", id: id, privateMode: true)
            if privateSuspended { streams.suspend(id, true) }
            updatePrivateControls()
        }
    }

    private func streamFinished(_ id: UUID, file: URL?) {
        guard let mode = streamModes.removeValue(forKey: id) else {
            if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            return
        }
        activeProgress[id] = nil
        if mode == .private {
            updatePrivateControls()
            if let file { exportPrivate(file) }
            return
        }
        guard let file else {
            failed(id)
            return
        }
        finishNormal(id, stagingFile: file)
    }

    private func finishNormal(_ id: UUID, stagingFile: URL) {
        guard let item = record(id), item.state == .inProgress, placing.insert(id).inserted else { return }
        let folder = resolveCustomFolder()
        let bookmark = folder == nil ? nil : UserDefaults.standard.data(forKey: bookmarkKey)
        let filename = item.engine == .direct ? item.filename : stagingFile.lastPathComponent
        release(id)
        pump()
        Self.placementQueue.async { [weak self] in
            let scoped = folder?.startAccessingSecurityScopedResource() ?? false
            defer { if scoped { folder?.stopAccessingSecurityScopedResource() } }
            let result = try? DownloadPlacement.move(stagingFile, named: filename,
                                                      localFolder: Self.downloadsFolder,
                                                      preferredFolder: bookmark == nil ? nil : folder)
            let size = result.flatMap { try? $0.url.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
            let storedName = result?.url.lastPathComponent
            let external = result?.usedPreferredFolder == true
            if result != nil { try? FileManager.default.removeItem(at: stagingFile.deletingLastPathComponent()) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.placing.remove(id) != nil else { return }
                self.list.update(id) {
                    $0.transfer = nil
                    guard let storedName else {
                        $0.state = .failed
                        $0.reason = "Check available storage"
                        return
                    }
                    $0.reason = nil
                    $0.state = .finished
                    $0.filename = storedName
                    $0.relativePath = storedName
                    $0.bytes = Int64(size)
                    $0.savedToFolder = external ? folder?.lastPathComponent : nil
                    $0.externalFolderBookmark = external ? bookmark : nil
                }
                if storedName != nil { self.discard(id) }
                self.save()
            }
        }
    }

    func start(_ download: WKDownload, mode: BrowsingMode, view: WKWebView) {
        let request = download.originalRequest
        let source = request?.url ?? URL(string: "about:blank")!
        var recordID: UUID?
        if mode == .normal {
            let safe = request?.httpMethod == "GET" && request?.value(forHTTPHeaderField: "Authorization") == nil
                ? DownloadPolicy.durableURL(source) : nil
            var item = DownloadRecord(filename: DownloadNaming.sanitize(nil, fallbackURL: safe),
                                      sourceURL: safe, startedAt: Date())
            item.engine = .web
            item.transfer = .running
            list.add(item, mode: .normal)
            recordID = item.id
            origins[item.id] = Origin(view)
            active[item.id] = source.host?.lowercased() ?? ""
            volatileURLs[item.id] = source
            save()
        }
        if mode == .private { privateViews[ObjectIdentifier(download)] = Origin(view) }
        attach(download, id: recordID, mode: mode, source: mode == .private ? URL(string: "about:blank")! : source)
    }

    private func attach(_ download: WKDownload, id: UUID?, mode: BrowsingMode, source: URL) {
        let key = ObjectIdentifier(download)
        downloads[key] = (download, id, mode, source)
        if let id {
            normalDestinations[key] = retainedDestinations.removeValue(forKey: id)
            let gate = ProgressGate()
            progressObservations[key] = download.progress.observe(\.completedUnitCount) { [weak self] progress, _ in
                guard gate.accept() else { return }
                let bytes = progress.completedUnitCount, total = progress.totalUnitCount
                Task { @MainActor in
                    guard let self, self.downloads[key]?.1 == id else { return }
                    self.measure(id, bytes, total)
                }
            }
        }
        download.delegate = self
        if mode == .private {
            if privateSuspended && download.progress.isPausable { download.progress.pause() }
            updatePrivateControls()
        }
    }

    func cancel(_ id: UUID) {
        guard !placing.contains(id), record(id)?.state == .inProgress else { return }
        list.update(id) { $0.state = .cancelled; $0.transfer = nil }
        direct[id]?.cancel()
        release(id)
        discard(id)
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
        pump()
    }

    func removeEntry(_ id: UUID) {
        guard list.records.contains(where: { $0.id == id && $0.state != .inProgress }) else { return }
        discard(id)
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
        for item in list.records where item.state == .finished { discard(item.id) }
        list.clearFinished()
        save()
    }

    /// Holds the folder's file-provider access until Quick Look closes.
    final class FileAccess: Identifiable {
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
        // fileMover can report both a binding dismissal and a completion.
        // Do not let the second signal delete the next file in the queue.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingPrivateExport == nil, !self.privateExports.isEmpty else { return }
            self.pendingPrivateExport = self.privateExports.removeFirst()
        }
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
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let key = ObjectIdentifier(download)
            downloads[key] = nil
            progressObservations[key] = nil
            if entry.2 == .private {
                privateViews[key] = nil
                if let file = privateDestinations.removeValue(forKey: key) {
                    try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
                }
                updatePrivateControls()
            }
            if let id = entry.1 {
                retainedDestinations[id] = normalDestinations.removeValue(forKey: key)
                failed(id, status: http.statusCode, after: http.value(forHTTPHeaderField: "Retry-After"))
            }
            return nil
        }
        let name = DownloadNaming.sanitize(suggestedFilename, fallbackURL: response.url)
        if entry.2 == .private {
            let folder = Self.privateTempFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(name)
            privateDestinations[ObjectIdentifier(download)] = destination
            return destination
        }
        let key = ObjectIdentifier(download)
        guard let id = entry.1 else { return nil }
        let folder = Self.normalTempFolder.appendingPathComponent(id.uuidString, isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return nil }
        let destination = folder.appendingPathComponent(name)
        normalDestinations[key] = destination
        list.update(id) {
            $0.filename = name
            $0.bytes = max(0, response.expectedContentLength)
        }
        save()
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        guard let entry = downloads.removeValue(forKey: key) else { return }
        progressObservations[key] = nil
        if entry.2 == .private {
            privateViews[key] = nil
            updatePrivateControls()
            // Export and clean up when the sheet closes.
            if let destination = privateDestinations.removeValue(forKey: key) {
                exportPrivate(destination)
            }
            return
        }
        guard let id = entry.1 else { return }
        activeProgress[id] = nil
        guard let staging = normalDestinations.removeValue(forKey: key) else {
            failed(id)
            return
        }
        finishNormal(id, stagingFile: staging)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let key = ObjectIdentifier(download)
        guard let entry = downloads.removeValue(forKey: key) else { return }
        progressObservations[key] = nil
        if entry.2 == .private {
            let destination = privateDestinations.removeValue(forKey: key)
            let origin = privateViews.removeValue(forKey: key)
            if let resumeData, let origin, origin.view != nil, privateRetries.count < 3 {
                privateRetries.append((resumeData, origin, destination))
            } else if let destination {
                try? FileManager.default.removeItem(at: destination.deletingLastPathComponent())
            }
            updatePrivateControls()
            return
        }
        if let id = entry.1 {
            retainedDestinations[id] = normalDestinations.removeValue(forKey: key)
            resumeTokens[id] = resumeData
            let ns = error as NSError
            failed(id, code: ns.domain == NSURLErrorDomain ? ns.code : nil)
        }
    }
}
