import Foundation

/// Membership is independent of sorting and card layout. Order lives in TabStore.
public struct TabIsland: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public internal(set) var name: String
    public internal(set) var spaceID: UUID
    public internal(set) var members: Set<UUID>
    public internal(set) var collapsed = false

    init(id: UUID = UUID(), name: String, spaceID: UUID, members: Set<UUID>, collapsed: Bool = false) {
        self.id = id
        self.name = name
        self.spaceID = spaceID
        self.members = members
        self.collapsed = collapsed
    }

    static func label(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(48))
    }
}

/// A single partition over the already sorted cards. Searching passes no islands.
public struct TabIslandLayout {
    public struct Section: Identifiable {
        public var id: UUID { island.id }
        public let island: TabIsland
        public let tabs: [TabRecord]
    }
    public let sections: [Section]
    public let loose: [TabRecord]

    public init(tabs: [TabRecord], islands: [TabIsland]) {
        guard !islands.isEmpty else { sections = []; loose = tabs; return }
        var owner = [UUID: UUID]()
        for island in islands {
            for id in island.members { owner[id] = island.id }
        }
        var grouped = [UUID: [TabRecord]]()
        var others = [TabRecord]()
        for tab in tabs {
            if !tab.isPrivate, let id = owner[tab.id] {
                grouped[id, default: []].append(tab)
            } else {
                others.append(tab)
            }
        }
        sections = islands.compactMap { island in
            guard let cards = grouped.removeValue(forKey: island.id) else { return nil }
            return Section(island: island, tabs: cards)
        }
        loose = others
    }
}

/// Just the removed pages and their positions. Never retain web views, cookies,
/// form contents, unrelated tab records or any Private tab in this record.
public struct TabCloseBatch: Sendable {
    public let profileID: UUID?
    public let spaceID: UUID
    public let pages: [TabRecord]
    public let islands: [TabIsland]
    let positions: [Int]
    let islandPositions: [UUID: Int]
    let selected: UUID?
    let placeholder: UUID?
    public var ids: Set<UUID> { Set(pages.map(\.id)) }

    public init?(closing requested: Set<UUID>, in store: TabStore, profileID: UUID?,
                 spaceID: UUID, assignment: [UUID: UUID], pinned: Set<UUID>, islands: [TabIsland]) {
        guard store.selected?.isPrivate != true else { return nil }
        var removed = [TabRecord]()
        var indices = [Int]()
        var hasSurvivor = false
        for (index, tab) in store.tabs.enumerated() {
            guard !tab.isPrivate, tab.profileID == profileID, assignment[tab.id] == spaceID else { continue }
            guard requested.contains(tab.id), !pinned.contains(tab.id), let url = tab.url,
                  AddressResolver.isStorableWebURL(url) else { hasSurvivor = true; continue }
            removed.append(tab)
            indices.append(index)
        }
        guard !removed.isEmpty else { return nil }
        let keys = Set(removed.map(\.id))
        self.spaceID = spaceID
        self.profileID = profileID
        positions = indices
        pages = removed
        selected = store.selectedID.flatMap { keys.contains($0) ? $0 : nil }
        placeholder = selected != nil && !hasSurvivor ? UUID() : nil
        var order = [UUID: Int]()
        for (i, island) in islands.enumerated() where island.spaceID == spaceID { order[island.id] = i }
        islandPositions = order
        self.islands = islands.compactMap { group in
            guard group.spaceID == spaceID else { return nil }
            var copy = group
            copy.members.formIntersection(keys)
            return copy.members.isEmpty ? nil : copy
        }
    }
}
