import Foundation

/// A finger owns only the interactive part of a swipe. Cards finishing their
/// exit keep independent offsets until their own animation completes.
public struct TabSwipes {
    public private(set) var active: UUID?
    private var offsets: [UUID: CGFloat] = [:]

    public init() {}

    public func offset(_ id: UUID) -> CGFloat { offsets[id] ?? 0 }
    public func exiting(_ id: UUID) -> Bool { offsets[id] != nil && active != id }

    public mutating func drag(_ id: UUID, by distance: CGFloat) {
        guard !exiting(id), active == nil || active == id else { return }
        active = id
        offsets[id] = distance
    }

    public mutating func end(_ id: UUID, exit: CGFloat? = nil) {
        guard active == id else { return }
        active = nil
        offsets[id] = exit
    }

    public mutating func finishExit(_ id: UUID) {
        if exiting(id) { offsets[id] = nil }
    }
}

/// A held selection is only a proposal. In particular a second finger never
/// changes the active Space, which would unmount the original recognizer.
public struct TabLiftSelection {
    public let anchor: UUID
    /// Private sessions have no destination Space.
    public let source: UUID?
    public private(set) var ids: Set<UUID>
    /// Newest first, excluding the anchor. Only two need a backing image.
    public private(set) var pickups: [UUID] = []
    public private(set) var destination: UUID?
    public private(set) var returnedToSource = false
    public private(set) var usedSecondFinger = false

    public init(anchor: UUID, source: UUID?) {
        self.anchor = anchor
        self.source = source
        ids = [anchor]
    }

    public mutating func tapCard(_ id: UUID, eligible: Set<UUID>) {
        guard destination == nil, id != anchor, eligible.contains(id) else { return }
        usedSecondFinger = true
        if ids.insert(id).inserted {
            pickups.insert(id, at: 0)
        } else {
            ids.remove(id)
            pickups.removeAll { $0 == id }
        }
    }

    public mutating func tapSpace(_ id: UUID) {
        guard let source else { return }
        usedSecondFinger = true
        returnedToSource = id == source
        destination = returnedToSource ? nil : id
    }

    /// The spotlight previews the action before the finger reaches the bar.
    public enum Bin: Equatable { case hidden, preview, armed }

    public func bin(at point: CGPoint, start: CGPoint, bar: CGRect) -> Bin {
        guard destination == nil, !returnedToSource, point.y - start.y >= 24,
              point.x >= bar.minX, point.x < bar.maxX, point.y < bar.maxY else { return .hidden }
        if point.y >= bar.minY { return .armed }
        return point.y >= bar.minY - 60 ? .preview : .hidden
    }

    public func closeIDs(previous: Bin, released: Bin, eligible: Set<UUID>) -> Set<UUID>? {
        guard previous == .armed, released == .armed, destination == nil,
              !returnedToSource, ids.isSubset(of: eligible) else { return nil }
        return ids
    }

    /// Validate the whole batch again at release. Never make a partial move.
    public func dropTarget(hover: UUID?, insideGrid: Bool, spaces: Set<UUID>, eligible: Set<UUID>) -> UUID? {
        guard let source, !returnedToSource, let target = hover ?? (insideGrid ? destination : nil),
              target != source, spaces.contains(source), spaces.contains(target),
              ids.isSubset(of: eligible) else { return nil }
        return target
    }
}

public enum TabReview {
    /// No tracking-parameter stripping, URL decoding or fragment folding.
    public static func key(_ url: URL?) -> String? {
        guard let url, AddressResolver.isStorableWebURL(url), url.user == nil, url.password == nil else { return nil }
        return url.absoluteString
    }

    public static func candidates(_ tabs: [TabRecord], profile: UUID?, selected: UUID?,
                                  pinned: Set<UUID>, used: [UUID: Date], cutoff: Date) -> [UUID: String] {
        let pages = tabs.filter { !$0.isPrivate && $0.profileID == profile && key($0.url) != nil }
        let protected = pinned.union(selected.map { [$0] } ?? [])
        var seen = Set(pages.filter { protected.contains($0.id) }.compactMap { key($0.url) })
        var result = [UUID: String]()
        for page in pages where !protected.contains(page.id) {
            guard let url = key(page.url) else { continue }
            if !seen.insert(url).inserted { result[page.id] = "Duplicate" }
            else if let last = used[page.id], last < cutoff { result[page.id] = "Inactive" }
        }
        return result
    }
}
