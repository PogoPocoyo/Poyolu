import AVFoundation
import Foundation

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
        return AVAssetDownloadURLSession(configuration: configuration, assetDownloadDelegate: self, delegateQueue: .main)
    }()

    func start(url: URL, bitrate: Int, title: String, cookies: [HTTPCookie], headers: [String: String], id: UUID) {
        var options: [String: Any] = [AVURLAssetHTTPCookiesKey: cookies]
        if !headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = headers }
        let asset = AVURLAsset(url: url, options: options)
        let taskOptions: [String: Any]? = bitrate > 0 ? [AVAssetDownloadTaskMinimumRequiredMediaBitrateKey: bitrate] : nil
        guard let task = session.makeAssetDownloadTask(asset: asset, assetTitle: title, assetArtworkData: nil,
                                                       options: taskOptions) else {
            finish(id, nil)
            return
        }
        lock.withLock { jobs[task.taskIdentifier] = Job(id: id, title: title) }
        task.resume()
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
        return short.isEmpty ? "Video" : short
    }
}
