import Foundation

/// Just the removed pages and their positions. Never retain web views, cookies,
/// form contents, unrelated tab records or any Private tab in this record.
public struct TabCloseBatch: Sendable {
    public let profileID: UUID?
    public let spaceID: UUID
    public let pages: [TabRecord]
    let positions: [Int]
    let selected: UUID?
    let placeholder: UUID?
    public var ids: Set<UUID> { Set(pages.map(\.id)) }

    public init?(closing requested: Set<UUID>, in store: TabStore, profileID: UUID?,
                 spaceID: UUID, assignment: [UUID: UUID], pinned: Set<UUID>) {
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
    }
}
