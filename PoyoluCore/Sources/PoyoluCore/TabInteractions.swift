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
    public let source: UUID
    public private(set) var ids: Set<UUID>
    public private(set) var destination: UUID?
    public private(set) var usedSecondFinger = false

    public init(anchor: UUID, source: UUID) {
        self.anchor = anchor
        self.source = source
        ids = [anchor]
    }

    public mutating func tapCard(_ id: UUID, eligible: Set<UUID>) {
        guard destination == nil, id != anchor, eligible.contains(id) else { return }
        usedSecondFinger = true
        if !ids.insert(id).inserted { ids.remove(id) }
    }

    public mutating func tapSpace(_ id: UUID) {
        usedSecondFinger = true
        destination = id == source ? nil : id
    }

    /// Validate the whole batch again at release. Never make a partial move.
    public func dropTarget(hover: UUID?, insideGrid: Bool, spaces: Set<UUID>, eligible: Set<UUID>) -> UUID? {
        guard let target = hover ?? (insideGrid ? destination : nil),
              target != source, spaces.contains(source), spaces.contains(target),
              ids.isSubset(of: eligible) else { return nil }
        return target
    }
}
