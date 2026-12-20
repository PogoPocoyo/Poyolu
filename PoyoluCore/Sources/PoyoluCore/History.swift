import Foundation

/// One visit in normal browsing history. Private tabs never create entries.
public struct HistoryEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var url: URL
    public var title: String
    public var visitedAt: Date

    public init(id: UUID = UUID(), url: URL, title: String, visitedAt: Date) {
        self.id = id
        self.url = url
        self.title = title
        self.visitedAt = visitedAt
    }
}

/// Normal browsing history, newest first.
public struct History: Equatable, Sendable {
    public static let defaultLimit = 10_000

    /// Replay edits made while disk loading was suspended in the order they
    /// were requested, including deletions rather than just new visits.
    public enum Mutation: Sendable {
        case visit(URL, String, Date)
        case title(String, URL)
        case remove(UUID)
        case clear(Date?)
        case forgetSite(String)
    }

    public mutating func apply(_ mutation: Mutation) {
        switch mutation {
        case let .visit(url, title, date): recordVisit(url: url, title: title, mode: .normal, at: date)
        case let .title(title, url): updateTitle(title, for: url, mode: .normal)
        case let .remove(id): remove(id)
        case let .clear(since?): clear(since: since)
        case .clear(nil): clearAll()
        case let .forgetSite(site): forgetSite(site)
        }
    }

    public private(set) var entries: [HistoryEntry]
    public let limit: Int

    public init(entries: [HistoryEntry] = [], limit: Int = History.defaultLimit) {
        self.entries = entries.sorted { $0.visitedAt > $1.visitedAt }
        self.limit = limit
        trim()
    }

    /// Records a visit. Only http(s) pages from normal tabs are recorded:
    /// passing `.private` does nothing, by design.
    public mutating func recordVisit(url: URL, title: String, mode: BrowsingMode, at date: Date) {
        guard mode == .normal, AddressResolver.isStorableWebURL(url) else { return }
        if let first = entries.first, first.url == url {
            // Reloads and same-page title updates don't add duplicate rows.
            entries[0].visitedAt = date
            if !title.isEmpty { entries[0].title = title }
            return
        }
        entries.insert(HistoryEntry(url: url, title: title, visitedAt: date), at: 0)
        trim()
    }

    /// Updates the title of the most recent visit to `url`.
    public mutating func updateTitle(_ title: String, for url: URL, mode: BrowsingMode) {
        guard mode == .normal, !title.isEmpty,
              let index = entries.firstIndex(where: { $0.url == url }) else { return }
        entries[index].title = title
    }

    /// The newest `limit` visits matching `query`. Stops scanning as soon as
    /// it has enough, so typing in the address bar doesn't walk all 10,000
    /// entries on every keystroke.
    public func search(_ query: String, limit: Int) -> [HistoryEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return Array(entries.prefix(limit)) }
        var result: [HistoryEntry] = []
        result.reserveCapacity(limit)
        for (index, entry) in entries.enumerated() {
            // A newer keystroke supersedes this search. Avoid scanning the
            // remaining 10,000 visits, with no cancellation lookup per row.
            if index.isMultiple(of: 64), Task.isCancelled { return [] }
            guard entry.title.localizedCaseInsensitiveContains(needle)
                || entry.url.absoluteString.localizedCaseInsensitiveContains(needle) else { continue }
            result.append(entry)
            if result.count == limit { break }
        }
        return result
    }

    /// Adds visits recorded elsewhere (e.g. while the saved history was still
    /// loading), newest first, without duplicating the newest one.
    public mutating func merge(newer: [HistoryEntry]) {
        guard !newer.isEmpty else { return }
        var combined = newer.sorted { $0.visitedAt > $1.visitedAt }
        if let oldest = combined.last, let first = entries.first, first.url == oldest.url {
            entries.removeFirst()
        }
        combined += entries
        entries = combined
        trim()
    }

    public func search(_ query: String) -> [HistoryEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedCaseInsensitiveContains(needle)
                || $0.url.absoluteString.localizedCaseInsensitiveContains(needle)
        }
    }

    public mutating func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    /// Removes every visit to `site` and its subdomains. Returns how many.
    @discardableResult
    public mutating func forgetSite(_ site: String) -> Int {
        let before = entries.count
        entries.removeAll { entry in
            guard let host = entry.url.host else { return false }
            return SiteKey.host(host, belongsTo: site)
        }
        return before - entries.count
    }

    /// Removes visits at or after `date` (e.g. "Last Hour").
    public mutating func clear(since date: Date) {
        entries.removeAll { $0.visitedAt >= date }
    }

    public mutating func clearAll() {
        entries.removeAll()
    }

    private mutating func trim() {
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }
}
