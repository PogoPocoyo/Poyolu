import Foundation

public enum DownloadState: String, Codable, Sendable {
    case inProgress
    case finished
    case failed
    case cancelled
}

/// A download in the normal-mode download list.
public struct DownloadRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var filename: String
    public var sourceURL: URL?
    // Optional additions keep pre-queue records readable.
    public var transfer: TransferPhase?
    public var recovery: TransferRecovery?
    public var receivedBytes: Int64?
    public var expectedBytes: Int64?
    public var engine: TransferEngine?
    public var attempts: Int?
    public var retryAt: Date?
    public var reason: String?
    public var priority: Int?
    public var bitrate: Int?
    /// Exact filename in the local or bookmarked external folder, once finished.
    public var relativePath: String?
    public var bytes: Int64
    public var startedAt: Date
    public var state: DownloadState
    /// Name of the user-chosen folder the file was moved to, if any.
    public var savedToFolder: String?
    /// Folder chosen when this file was saved, not the current preference.
    public var externalFolderBookmark: Data?

    public init(id: UUID = UUID(), filename: String, sourceURL: URL?, relativePath: String? = nil,
                bytes: Int64 = 0, startedAt: Date, state: DownloadState = .inProgress) {
        self.id = id
        self.filename = filename
        self.sourceURL = sourceURL
        self.relativePath = relativePath
        self.bytes = bytes
        self.startedAt = startedAt
        self.state = state
    }
}

/// The download history shown in the Downloads panel. Private downloads are
/// never added: `add` ignores them.
public struct DownloadList: Codable, Equatable, Sendable {
    public private(set) var records: [DownloadRecord]

    public init(records: [DownloadRecord] = []) {
        self.records = records
    }

    public mutating func add(_ record: DownloadRecord, mode: BrowsingMode) {
        guard mode == .normal else { return }
        records.insert(record, at: 0)
    }

    public mutating func update(_ id: UUID, _ change: (inout DownloadRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        change(&records[index])
    }

    public mutating func remove(_ id: UUID) {
        records.removeAll { $0.id == id }
    }

    public mutating func clearFinished() {
        records.removeAll { $0.state == .finished }
    }

    /// Legacy records lack recovery metadata. Never guess a request for them.
    public mutating func markInterrupted() {
        for index in records.indices where records[index].state == .inProgress {
            records[index].recovery = nil
            if records[index].engine != nil, records[index].sourceURL != nil {
                if records[index].transfer != .queued && records[index].transfer != .waiting {
                    records[index].transfer = .paused
                }
            } else {
                records[index].state = .failed
                records[index].transfer = nil
            }
        }
    }
}

public enum DownloadNaming {
    /// A safe file name from a server-suggested name.
    public static func sanitize(_ suggested: String?, fallbackURL: URL?) -> String {
        var name = (suggested ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty, let last = fallbackURL?.lastPathComponent, last != "/" {
            name = last.removingPercentEncoding ?? last
        }
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>\u{0}").union(.controlCharacters)
        name = String(name.unicodeScalars.map { forbidden.contains($0) ? "_" : Character($0) })
        name = String(name.drop(while: { $0 == "." }))
        if name.isEmpty { name = "download" }
        guard name.utf8.count > 220 else { return name }
        let ext = prefix((name as NSString).pathExtension, withinUTF8Bytes: 32)
        let suffix = ext.isEmpty ? "" : "." + ext
        let base = prefix((name as NSString).deletingPathExtension, withinUTF8Bytes: 220 - suffix.utf8.count)
        // Leave bytes for the duplicate-name suffix, without splitting a character.
        return (base.isEmpty ? "download" : base) + suffix
    }

    private static func prefix(_ text: String, withinUTF8Bytes limit: Int) -> String {
        var count = 0
        var end = text.startIndex
        while end < text.endIndex {
            let next = text.index(after: end)
            let size = text[end..<next].utf8.count
            guard count + size <= limit else { break }
            count += size
            end = next
        }
        return String(text[..<end])
    }

    /// `name`, or "name (2).ext", "name (3).ext"... if taken.
    public static func unique(_ name: String, existing: Set<String>) -> String {
        guard existing.contains(name) else { return name }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        var counter = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) (\(counter))" : "\(base) (\(counter)).\(ext)"
            if !existing.contains(candidate) { return candidate }
            counter += 1
        }
    }
}

/// Shared final placement for ordinary and streamed downloads. A preferred
/// directory may be unavailable; a failed move there keeps the staging file
/// available for the app's local fallback. Never replaces an existing file.
public enum DownloadPlacement {
    public struct Result {
        public let url: URL
        public let usedPreferredFolder: Bool
    }

    public static func move(_ source: URL, named filename: String, localFolder: URL,
                            preferredFolder: URL?) throws -> Result {
        let fm = FileManager.default
        let name = DownloadNaming.sanitize(filename, fallbackURL: nil)
        func place(in folder: URL) throws -> URL {
            let names = Set(try fm.contentsOfDirectory(atPath: folder.path))
            let target = folder.appendingPathComponent(DownloadNaming.unique(name, existing: names))
            try fm.moveItem(at: source, to: target)
            return target
        }
        if let preferredFolder, let url = try? place(in: preferredFolder) {
            return Result(url: url, usedPreferredFolder: true)
        }
        return Result(url: try place(in: localFolder), usedPreferredFolder: false)
    }
}

public enum TransferRecovery: String, Codable, Sendable {
    case resumed, restarted
}

public enum DownloadSection: String, CaseIterable, Sendable {
    case active = "Active", queued = "Queued", paused = "Paused", failed = "Failed"
    case completed = "Completed", cancelled = "Cancelled"
}

extension DownloadRecord {
    public var section: DownloadSection {
        switch state {
        case .finished: return .completed
        case .failed: return .failed
        case .cancelled: return .cancelled
        case .inProgress:
            switch transfer {
            case .queued, .waiting: return .queued
            case .paused: return .paused
            default: return .active
            }
        }
    }
}

public enum TransferPhase: String, Codable, Sendable {
    case queued, running, paused, waiting, pausing
}
public enum TransferEngine: String, Codable, Sendable {
    case direct, web, stream
}

public enum DownloadPolicy {
    /// Never replay a signed query, credential-bearing URL or a non-HTTPS request.
    public static func durableURL(_ url: URL?) -> URL? {
        guard let url, url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              !url.pathComponents.contains(where: { $0.count > 96 }) else { return nil }
        return url
    }

    public static func delay(attempt: Int, status: Int?, networkCode: Int?,
                             retryAfter: String? = nil, now: Date = Date()) -> TimeInterval? {
        let times: [Double] = [2, 5, 15]
        guard times.indices.contains(attempt) else { return nil }
        if let status {
            guard [408, 429, 500, 502, 503, 504].contains(status) else { return nil }
        } else {
            guard let code = networkCode, [-1001, -1003, -1004, -1005, -1006, -1009].contains(code) else { return nil }
        }
        var wait = times[attempt]
        if let value = retryAfter {
            if let seconds = Double(value), seconds.isFinite, seconds >= 0 {
                wait = max(wait, seconds)
            } else {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
                guard let date = formatter.date(from: value) else { return nil }
                wait = max(wait, date.timeIntervalSince(now))
            }
        }
        return wait <= 86400 ? wait : nil
    }

    public static func strong(_ tag: String?) -> String? {
        guard let tag, tag.count >= 2, tag.first == "\"", tag.last == "\"",
              !tag.dropFirst().dropLast().contains("\"") else { return nil }
        return tag
    }

    public enum Response: Equatable, Sendable {
        case replace, append(Int64), restart, reject
    }

    public static func response(status: Int, offset: Int64, previous: String?, current: String?,
                                range: String?, length: Int64, total: Int64) -> Response {
        if status == 200 { return .replace }
        if status == 416 && offset > 0 { return .restart }
        guard status == 206, offset > 0, let tag = strong(previous), tag == strong(current),
              let value = range, value.lowercased().hasPrefix("bytes ") else { return .reject }
        let fields = value.dropFirst(6).split(whereSeparator: { $0 == "-" || $0 == "/" })
        guard fields.count == 3, Int64(fields[0]) == offset, let end = Int64(fields[1]),
              let size = Int64(fields[2]), size > offset, end == size - 1,
              String(value.dropFirst(6)) == "\(offset)-\(end)/\(size)",
              total <= 0 || size == total, length < 0 || length == size - offset else { return .reject }
        return .append(size)
    }

    public static func next(_ records: [DownloadRecord], active: [UUID: String], limit: Int,
                            host: (DownloadRecord) -> String) -> UUID? {
        guard active.count < min(6, max(1, limit)) else { return nil }
        // Preserve reverse traversal and the first match at equal priority.
        var best: (id: UUID, priority: Int)?
        for item in records.reversed() {
            guard item.state == .inProgress, item.transfer == .queued, active[item.id] == nil else { continue }
            var matches = 0
            for value in active.values where value == host(item) { matches += 1 }
            guard matches < 2 else { continue }
            let priority = item.priority ?? 0
            if let best, best.priority <= priority { continue }
            best = (item.id, priority)
        }
        return best?.id
    }
}
