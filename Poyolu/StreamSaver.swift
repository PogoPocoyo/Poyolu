import AVFoundation
import Foundation
import PoyoluCore

/// Saves an HLS stream (the kind most video sites play) as one video file:
/// iOS downloads it at the quality asked for, with its sound, and it's then
/// copied, without re-encoding, into an .mp4 (or .mov when the codecs need
/// it). Streams locked with DRM can't be saved.
final class StreamSaver: NSObject, AVAssetDownloadDelegate {
    struct Job {
        let id: UUID
        let title: String
        var location: URL?
    }

    /// Progress from 0 to 1.
    var onProgress: (@MainActor (UUID, Double) -> Void)?
    /// The finished file, or nil when it failed.
    var onFinish: (@MainActor (UUID, URL?) -> Void)?

    private var jobs: [Int: Job] = [:]
    private let lock = NSLock()

    private lazy var session: AVAssetDownloadURLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: "com.pogopocoyo.Poyolu.streams")
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        return AVAssetDownloadURLSession(configuration: configuration, assetDownloadDelegate: self, delegateQueue: .main)
    }()

    private var live = [UUID: AVAssetDownloadTask]()
    func canSuspend(_ id: UUID) -> Bool { lock.withLock { live[id] != nil } }
    func suspend(_ id: UUID, _ pause: Bool) {
        guard let task = lock.withLock({ live[id] }) else { return }
        if pause { task.suspend() } else { task.resume() }
    }

    func start(url: URL, bitrate: Int, title: String, id: UUID, privateMode: Bool = false) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [HTTPCookie]()])
        let taskOptions: [String: Any]? = bitrate > 0 ? [AVAssetDownloadTaskMinimumRequiredMediaBitrateKey: bitrate] : nil
        guard let task = session.makeAssetDownloadTask(asset: asset, assetTitle: title, assetArtworkData: nil,
                                                       options: taskOptions) else {
            finish(id, nil)
            return
        }
        task.taskDescription = privateMode ? "private" : id.uuidString
        lock.withLock {
            jobs[task.taskIdentifier] = Job(id: id, title: title)
            live[id] = task
        }
        task.resume()
    }

    /// Reattach surviving ordinary asset tasks without starting a second copy.
    /// An expired private session never creates a history or recovery record.
    func reconcile(_ records: [DownloadRecord], completion: @escaping @MainActor ([UUID]) -> Void) {
        session.getAllTasks { tasks in
            DispatchQueue.main.async {
                var restored = [UUID]()
                for case let task as AVAssetDownloadTask in tasks {
                    if self.lock.withLock({ self.jobs[task.taskIdentifier] != nil }) { continue }
                    guard let description = task.taskDescription, let id = UUID(uuidString: description),
                          let record = records.first(where: { $0.id == id }) else {
                        task.cancel()
                        continue
                    }
                    if task.state == .running { task.suspend() }
                    self.lock.withLock {
                        self.live[id] = task
                        self.jobs[task.taskIdentifier] = Job(id: id, title: (record.filename as NSString).deletingPathExtension)
                    }
                    restored.append(id)
                }
                completion(restored)
            }
        }
    }

    func cancel(_ id: UUID) {
        session.getAllTasks { tasks in
            let key = self.lock.withLock { self.jobs.first { $0.value.id == id }?.key }
            tasks.first { $0.taskIdentifier == key }?.cancel()
        }
    }

    // MARK: AVAssetDownloadDelegate

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        lock.withLock { jobs[assetDownloadTask.taskIdentifier]?.location = location }
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didLoad timeRange: CMTimeRange,
                    totalTimeRangesLoaded loadedTimeRanges: [NSValue], timeRangeExpectedToLoad: CMTimeRange) {
        guard let job = lock.withLock({ jobs[assetDownloadTask.taskIdentifier] }) else { return }
        let expected = timeRangeExpectedToLoad.duration.seconds
        guard expected > 0 else { return }
        let loaded = loadedTimeRanges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let value = min(0.97, loaded / expected)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onProgress?(job.id, value) } }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let job = lock.withLock({ jobs.removeValue(forKey: task.taskIdentifier) }) else { return }
        lock.withLock { live[job.id] = nil }
        guard error == nil, let location = job.location else {
            if let location = job.location { try? FileManager.default.removeItem(at: location) }
            finish(job.id, nil)
            return
        }
        Task {
            let file = await Self.export(location, title: job.title)
            try? FileManager.default.removeItem(at: location)
            self.finish(job.id, file)
        }
    }

    private func finish(_ id: UUID, _ file: URL?) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onFinish?(id, file) } }
    }

    /// Copies the downloaded stream into one file, without re-encoding.
    private static func export(_ package: URL, title: String) async -> URL? {
        let asset = AVURLAsset(url: package)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SavedStreams-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = DownloadNamingForVideo.base(title)
        for (type, ext) in [(AVFileType.mp4, "mp4"), (AVFileType.mov, "mov")] {
            guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { continue }
            let output = folder.appendingPathComponent("\(name).\(ext)")
            try? FileManager.default.removeItem(at: output)
            do {
                try await exporter.export(to: output, as: type)
                return output
            } catch {
                continue
            }
        }
        try? FileManager.default.removeItem(at: folder)
        return nil
    }
}

enum DownloadNamingForVideo {
    /// A file name from the page title: no slashes or odd characters, not too long.
    static func base(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\?%*|\"<>:").union(.newlines).union(.controlCharacters)
        let cleaned = title.components(separatedBy: bad).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let short = String(cleaned.prefix(80)).trimmingCharacters(in: .whitespaces)
        return DownloadNaming.sanitize(short.isEmpty ? "Video" : short, fallbackURL: nil)
    }
}
