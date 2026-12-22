import Foundation

/// Trackers blocked, day by day, for the Privacy Report. Kept for 30 days.
public struct PrivacyReport: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        public var date: String
        public var total: Int
        /// Blocked requests by tracker site (e.g. doubleclick.net).
        public var trackers: [String: Int]
    }

    public private(set) var days: [Day] = []

    public init() {}

    static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    public mutating func record(trackers: [String], on date: Date = Date(), calendar: Calendar = .current) {
        guard !trackers.isEmpty else { return }
        let key = Self.key(date, calendar: calendar)
        if days.last?.date != key { days.append(Day(date: key, total: 0, trackers: [:])) }
        days[days.count - 1].total += trackers.count
        for tracker in trackers { days[days.count - 1].trackers[tracker, default: 0] += 1 }
        if days.count > 30 { days.removeFirst(days.count - 30) }
    }

    /// The last seven days, oldest first, with 0 for days with nothing blocked.
    public func week(ending date: Date = Date(), calendar: Calendar = .current) -> [(date: Date, count: Int)] {
        let today = calendar.startOfDay(for: date)
        return (0..<7).reversed().map { back in
            let day = calendar.date(byAdding: .day, value: -back, to: today) ?? today
            let key = Self.key(day, calendar: calendar)
            return (day, days.first { $0.date == key }?.total ?? 0)
        }
    }

    public func weekTotal(ending date: Date = Date(), calendar: Calendar = .current) -> Int {
        week(ending: date, calendar: calendar).reduce(0) { $0 + $1.count }
    }

    /// The trackers blocked most this week, most first.
    public func topTrackers(_ limit: Int = 10, ending date: Date = Date(), calendar: Calendar = .current) -> [(site: String, count: Int)] {
        let keys = Set(week(ending: date, calendar: calendar).map { Self.key($0.date, calendar: calendar) })
        var counts: [String: Int] = [:]
        for day in days where keys.contains(day.date) {
            for (site, count) in day.trackers { counts[site, default: 0] += count }
        }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit).map { ($0.key, $0.value) }
    }

    public mutating func clear() { days = [] }
}
