#if canImport(Darwin)
import Foundation

/// One serial delegate queue per active public transfer. File bytes never pass through
/// the main actor. A validator is installed only after the previous file is truncated.
public final class PublicTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    struct Version: Codable { let tag: String; let size: Int64 }
    public enum Outcome: Sendable {
        case complete(URL)
        case restart
        case failed(Int?, Int?, String?)
    }
    private let folder: URL
    private let url: URL
    private let progress: @Sendable (Int64, Int64) -> Void
    private let done: @Sendable (Outcome) -> Void
    private var file: URL { folder.appendingPathComponent("partial") }
    private var metadata: URL { folder.appendingPathComponent("version.json") }
    private var version: Version?
    private var received: Int64 = 0
    private var total: Int64 = -1
    private var handle: FileHandle?
    private var outcome: Outcome?
    private var last = 0.0
    private var task: URLSessionDataTask?
    private let lock = NSLock()
    private var cancelled = false

    private let transport: URLProtocol.Type?
    public init(url: URL, folder: URL, transport: URLProtocol.Type? = nil, progress: @escaping @Sendable (Int64, Int64) -> Void,
         done: @escaping @Sendable (Outcome) -> Void) {
        self.transport = transport
        self.url = url
        self.folder = folder
        self.progress = progress
        self.done = done
    }

    public func cancel() {
        lock.withLock { cancelled = true; task?.cancel() }
    }

    public func start(reset: Bool) {
        guard DownloadPolicy.durableURL(url) != nil else { done(.failed(nil, nil, nil)); return }
        DispatchQueue.global(qos: .utility).async { [self] in
            do {
                let fm = FileManager.default
                if reset, fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
                #if os(iOS)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                #else
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                #endif
                var directory = folder
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try directory.setResourceValues(values)
                var request = URLRequest(url: url)
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                if let data = try? Data(contentsOf: metadata),
                   let stored = try? JSONDecoder().decode(Version.self, from: data),
                   let tag = DownloadPolicy.strong(stored.tag),
                   let count = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, count > 0 {
                    version = stored
                    received = Int64(count)
                    request.setValue("bytes=\(count)-", forHTTPHeaderField: "Range")
                    request.setValue(tag, forHTTPHeaderField: "If-Range")
                }
                let config = URLSessionConfiguration.ephemeral
                if let transport { config.protocolClasses = [transport] }
                config.urlCache = nil
                config.httpCookieStorage = nil
                config.urlCredentialStorage = nil
                config.httpShouldSetCookies = false
                let queue = OperationQueue()
                queue.maxConcurrentOperationCount = 1
                queue.qualityOfService = .utility
                let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
                let transfer = session.dataTask(with: request)
                lock.withLock {
                    task = transfer
                    if cancelled { transfer.cancel() } else { transfer.resume() }
                }
            } catch { done(.failed(nil, nil, nil)) }
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Do not forward a range or follow a redirect to a login page.
        completionHandler(nil)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        let code = http.statusCode
        let tag = http.value(forHTTPHeaderField: "ETag")
        let length = response.expectedContentLength
        let encoding = http.value(forHTTPHeaderField: "Content-Encoding")?.lowercased() ?? "identity"
        guard encoding == "identity", http.mimeType != "text/html" else {
            outcome = .failed(code, nil, nil); completionHandler(.cancel); return
        }
        do {
            switch DownloadPolicy.response(status: code, offset: received, previous: version?.tag, current: tag,
                     range: http.value(forHTTPHeaderField: "Content-Range"), length: length, total: version?.size ?? -1) {
            case .replace:
                if FileManager.default.fileExists(atPath: metadata.path) { try FileManager.default.removeItem(at: metadata) }
                try Data().write(to: file, options: .atomic)
                received = 0
                total = length
                if let tag = DownloadPolicy.strong(tag) {
                    try JSONEncoder().encode(Version(tag: tag, size: total)).write(to: metadata, options: .atomic)
                }
            case .append(let size): total = size
            case .restart:
                outcome = .restart
                completionHandler(.cancel); return
            case .reject:
                outcome = .failed(code, nil, http.value(forHTTPHeaderField: "Retry-After"))
                completionHandler(.cancel); return
            }
            let writer = try FileHandle(forWritingTo: file)
            let start = try writer.seekToEnd()
            guard start == UInt64(received) else { try writer.close(); completionHandler(.cancel); return }
            handle = writer
            progress(received, total)
            completionHandler(.allow)
        } catch { outcome = .failed(nil, nil, nil); completionHandler(.cancel) }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let handle, outcome == nil else { return }
        do {
            try handle.write(contentsOf: data)
            received += Int64(data.count)
            let now = ProcessInfo.processInfo.systemUptime
            if now - last >= 0.25 { progress(received, total); last = now }
        } catch { outcome = .failed(nil, nil, nil); dataTask.cancel() }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        do { try handle?.close() } catch { outcome = .failed(nil, nil, nil) }
        if let outcome { done(outcome); return }
        if let error {
            let ns = error as NSError
            done(.failed(nil, ns.domain == NSURLErrorDomain ? ns.code : nil, nil))
        } else if handle != nil && (total < 0 || received == total) { done(.complete(file)) }
        else { done(.failed(nil, nil, nil)) }
    }
}
#endif
