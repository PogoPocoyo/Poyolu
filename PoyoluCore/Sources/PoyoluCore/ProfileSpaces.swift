import Foundation
#if canImport(Darwin)
import Observation
#endif

/// Arc-style spaces: named, coloured groups of normal tabs. Private tabs
/// live in their own Private section instead. Each tab belongs to the space
/// that was open when it first appeared.
@available(macOS 14, *)
@MainActor
#if canImport(Darwin)
@Observable
#endif
public final class ProfileSpaces {
    public struct Space: Codable, Identifiable, Equatable {
        public var id: UUID
        public var name: String
        /// Hue in degrees (0–360) for the space's colour.
        public var hue: Double
        /// Set once the person picks a colour for the group: the Haze
        /// background then takes the group's colour.
        public var tinted: Bool? = nil
        public var profileID: UUID? = nil
        public var originalID: UUID? = nil
    }

    private struct Saved: Codable {
        var spaces: [Space]
        var currentID: UUID
        var assignment: [UUID: UUID]
        var lastSelected: [UUID: UUID]
        var currentByOwner: [String: UUID]?
        var islands: [TabIsland]?
    }

    private var allSpaces: [Space]
    private var allIslands: [TabIsland] = []
    private var currentByOwner: [String: UUID] = [:]
    public private(set) var owner: UUID?
    public var spaces: [Space] { allSpaces.filter { $0.profileID == owner } }

    private func key(_ profile: UUID?) -> String { profile?.uuidString ?? "default" }
    private func remembered(_ profile: UUID?) -> UUID? {
        let candidates = allSpaces.filter { $0.profileID == profile }
        return candidates.first { $0.id == currentByOwner[key(profile)] }?.id ?? candidates.first?.id
    }

    public private(set) var currentID: UUID
    public private(set) var assignment: [UUID: UUID]
    /// The tab last selected in each space, to return to it.
    private var lastSelected: [UUID: UUID]

    private let defaults: UserDefaults
    private static let key = "poyolu.spaces.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Saved.self, from: data), !saved.spaces.isEmpty {
            allSpaces = saved.spaces
            allIslands = saved.islands ?? []
            currentByOwner = saved.currentByOwner ?? ["default": saved.currentID]
            currentID = saved.spaces.first { $0.profileID == nil && $0.id == saved.currentID }?.id
                ?? saved.spaces.first { $0.profileID == nil }?.id ?? saved.spaces[0].id
            assignment = saved.assignment
            lastSelected = saved.lastSelected
        } else {
            let personal = Space(id: UUID(), name: "Personal", hue: 12)
            allSpaces = [personal,
                      Space(id: UUID(), name: "Work", hue: 212),
                      Space(id: UUID(), name: "Travel", hue: 168)]
            currentID = personal.id
            assignment = [:]
            lastSelected = [:]
        }
    }

    public var current: Space { spaces.first { $0.id == currentID } ?? spaces[0] }

    public func space(_ id: UUID) -> Space? { spaces.first { $0.id == id } }

    /// The space a normal tab belongs to (the current one until it is adopted).
    public func spaceID(for tabID: UUID) -> UUID { assignment[tabID] ?? currentID }

    /// Legacy groups belonged to no profile. Keep their IDs for Default;
    /// clone only groups actually used by another account, once per owner.
    /// Session records, not group metadata, determine each tab's sign-in.
    public func reconcile(_ tabs: TabStore, profiles: SignInProfiles) {
        let normal = tabs.tabs(in: .normal)
        let live = Set(normal.map(\.id))
        let lookup = Dictionary(allSpaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var changed = false
        for tab in normal {
            guard let old = assignment[tab.id],
                  let source = lookup[old],
                  source.profileID != tab.profileID else { continue }
            let copy = allSpaces.first { $0.profileID == tab.profileID && $0.originalID == old }
                ?? Space(id: UUID(), name: source.name, hue: source.hue, tinted: source.tinted,
                         profileID: tab.profileID, originalID: old)
            if !allSpaces.contains(where: { $0.id == copy.id }) { allSpaces.append(copy) }
            assignment[tab.id] = copy.id
            if lastSelected[old] == tab.id { lastSelected[copy.id] = tab.id }
            if currentByOwner[key(source.profileID)] == old { currentByOwner[key(tab.profileID)] = copy.id }
            changed = true
        }
        for profile in profiles.all where remembered(profile.id) == nil {
            allSpaces.append(Space(id: UUID(), name: profile.name, hue: 12, profileID: profile.id))
            changed = true
        }
        let target = profiles.preferredID
        guard let current = remembered(target) else { return }
        if owner != target { owner = target }
        if currentID != current { currentID = current }
        let valid = Set(allSpaces.map(\.id))
        for tab in normal where assignment[tab.id].map(valid.contains) != true {
            assignment[tab.id] = remembered(tab.profileID)
            changed = true
        }
        for id in assignment.keys where !live.contains(id) {
            assignment[id] = nil
            changed = true
        }
        if !allIslands.isEmpty {
            let pages = Set(normal.lazy.filter { $0.url != nil }.map(\.id))
            var seen = Set<UUID>()
            var clean: [TabIsland] = []
            for var island in allIslands where valid.contains(island.spaceID) {
                island.members = island.members.filter {
                    pages.contains($0) && assignment[$0] == island.spaceID && seen.insert($0).inserted
                }
                if !island.members.isEmpty { clean.append(island) }
            }
            if clean != allIslands { allIslands = clean; changed = true }
        }
        for (space, tab) in lastSelected where assignment[tab] != space {
            lastSelected[space] = nil
            changed = true
        }
        if changed { save() }
    }

    public func visibleTabs(in store: TabStore) -> [TabRecord] {
        store.tabs.filter { $0.mode == .normal && $0.profileID == owner }
    }

    /// A profile switch (or closing the last Private tab) can leave the
    /// session pointing at a neighbour from another account.
    public func resolveSelection(_ store: inout TabStore, returningFromPrivate: Bool = false) {
        if let selected = store.selected {
            if selected.isPrivate { return }
            if !returningFromPrivate && selected.profileID == owner { return }
        }
        let candidates = visibleTabs(in: store).filter { assignment[$0.id] == currentID }
        if let target = candidates.first(where: { $0.id == lastSelected[currentID] }) ?? candidates.last {
            store.select(target.id)
        } else {
            let blank = store.open(mode: .normal, profileID: owner)
            assignment[blank.id] = currentID
            save()
        }
    }

    /// Closed/archived tabs from before migration may reference the old ID.
    public func restoredSpace(_ id: UUID, profileID: UUID?) -> UUID? {
        allSpaces.first { $0.profileID == profileID && ($0.id == id || $0.originalID == id) }?.id
            ?? remembered(profileID)
    }

    public func didSelect(tabID: UUID) {
        guard let space = assignment[tabID], self.space(space) != nil else { return }
        // Selecting tabs happens a lot; only touch state (and redraw views
        // that read it) when something actually changes.
        guard currentID != space || lastSelected[space] != tabID else { return }
        if currentID != space { currentID = space }
        lastSelected[space] = tabID
        save()
    }

    public func lastSelectedTab(in spaceID: UUID) -> UUID? { lastSelected[spaceID] }

    public func setCurrent(_ id: UUID) {
        guard spaces.contains(where: { $0.id == id }) else { return }
        currentID = id
        save()
    }

    /// Batch assignments so restoring N tabs doesn't rewrite the Spaces file N times.
    public func assignRestoredTabs(_ mapping: [UUID: UUID], store: TabStore) {
        let ids = Set(visibleTabs(in: store).map(\.id))
        let valid = Set(spaces.map(\.id))
        var changed = false
        for (id, target) in mapping where ids.contains(id) && valid.contains(target) {
            assignment[id] = target
            changed = true
        }
        if changed { save() }
    }

    public func move(tabID: UUID, to spaceID: UUID) {
        guard let from = assignment[tabID], space(from) != nil, space(spaceID) != nil else { return }
        guard from != spaceID else { return }
        detach([tabID])
        assignment[tabID] = spaceID
        save()
    }

    @discardableResult
    public func addSpace(named name: String) -> Space {
        let hues: [Double] = [12, 212, 168, 280, 40, 330, 100, 250]
        let used = Set(spaces.map(\.hue))
        let hue = hues.first { !used.contains($0) } ?? Double((spaces.count * 47) % 360)
        let space = Space(id: UUID(), name: name.isEmpty ? "Space \(spaces.count + 1)" : name, hue: hue, profileID: owner)
        allSpaces.append(space)
        save()
        return space
    }

    public func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = allSpaces.firstIndex(where: { $0.id == id && $0.profileID == owner }) else { return }
        allSpaces[index].name = trimmed
        save()
    }

    /// Gives a space a chosen colour (a hue in degrees), or nil for none.
    public func setHue(_ id: UUID, _ hue: Double?) {
        guard let index = allSpaces.firstIndex(where: { $0.id == id && $0.profileID == owner }) else { return }
        if let hue { allSpaces[index].hue = hue }
        allSpaces[index].tinted = hue != nil
        save()
    }

    public func shift(_ id: UUID, by step: Int) {
        let slots = allSpaces.indices.filter { allSpaces[$0].profileID == owner }
        guard let index = slots.firstIndex(where: { allSpaces[$0].id == id }),
              (step == -1 || step == 1), slots.indices.contains(index + step) else { return }
        allSpaces.swapAt(slots[index], slots[index + step])
        save()
    }

    public func remove(_ id: UUID, relocatingTo destination: UUID? = nil) {
        if let destination, destination == id || space(destination) == nil { return }
        guard spaces.count > 1, let index = allSpaces.firstIndex(where: { $0.id == id && $0.profileID == owner }) else { return }
        allSpaces.remove(at: index)
        let fallback = destination ?? spaces[0].id
        for (tab, space) in assignment where space == id { assignment[tab] = fallback }
        for index in allIslands.indices where allIslands[index].spaceID == id {
            allIslands[index].spaceID = fallback
        }
        if currentID == id { currentID = fallback }
        lastSelected[id] = nil
        save()
    }

    private func save() {
        currentByOwner[key(owner)] = currentID
        let saved = Saved(spaces: allSpaces, currentID: remembered(nil) ?? currentID, assignment: assignment,
                          lastSelected: lastSelected, currentByOwner: currentByOwner, islands: allIslands)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.key) }
    }
}

@available(macOS 14, *)
extension ProfileSpaces {
    public func islands(in spaceID: UUID) -> [TabIsland] {
        guard space(spaceID) != nil else { return [] }
        return allIslands.filter { $0.spaceID == spaceID }
    }

    /// A tab belongs to at most one island. Drop empty islands, keep singletons.
    private func detach(_ ids: Set<UUID>, except keep: UUID? = nil) {
        for i in allIslands.indices where allIslands[i].id != keep && !allIslands[i].members.isDisjoint(with: ids) {
            allIslands[i].members.subtract(ids)
        }
        allIslands.removeAll { $0.members.isEmpty }
    }

    public func ungroup(_ ids: Set<UUID>, in source: UUID) {
        guard space(source) != nil else { return }
        detach(ids.filter { assignment[$0] == source })
        save()
    }

    public func group(_ ids: Set<UUID>, in source: UUID, name: String, addingTo target: UUID? = nil) {
        guard space(source) != nil else { return }
        let picked = ids.filter { assignment[$0] == source }
        guard !picked.isEmpty else { return }
        if let target {
            guard allIslands.contains(where: { $0.id == target && $0.spaceID == source }) else { return }
            detach(picked, except: target)
            if let index = allIslands.firstIndex(where: { $0.id == target && $0.spaceID == source }) {
                allIslands[index].members.formUnion(picked)
                allIslands[index].collapsed = false
            }
        } else {
            guard let label = TabIsland.label(name) else { return }
            detach(picked)
            allIslands.append(TabIsland(name: label, spaceID: source, members: picked))
        }
        save()
    }

    public func renameIsland(_ id: UUID, to text: String) {
        guard let index = allIslands.firstIndex(where: { $0.id == id }),
              space(allIslands[index].spaceID) != nil, let name = TabIsland.label(text) else { return }
        allIslands[index].name = name
        save()
    }

    public func toggleIsland(_ id: UUID) {
        guard let index = allIslands.firstIndex(where: { $0.id == id }),
              space(allIslands[index].spaceID) != nil else { return }
        allIslands[index].collapsed.toggle()
        save()
    }

    /// Whole islands travel together. Moving only some members detaches those cards.
    public struct MoveReceipt {
        public let source: UUID
        public let target: UUID
        public let ids: Set<UUID>
        fileprivate let before: [TabIsland]
        fileprivate let after: [TabIsland]
    }

    public func transfer(_ ids: Set<UUID>, from source: UUID, to target: UUID) -> MoveReceipt? {
        guard source != target, space(source) != nil, space(target) != nil, !ids.isEmpty,
              ids.allSatisfy({ assignment[$0] == source }) else { return nil }
        let before = allIslands.filter { $0.spaceID == source || $0.spaceID == target }
        moveSelection(ids, from: source, to: target)
        return MoveReceipt(source: source, target: target, ids: ids, before: before,
                           after: allIslands.filter { $0.spaceID == source || $0.spaceID == target })
    }

    /// Refuse stale receipts instead of overwriting subsequent edits.
    public func undoTransfer(_ receipt: MoveReceipt) -> Bool {
        let source = receipt.source, target = receipt.target
        guard space(source) != nil, space(target) != nil,
              receipt.ids.allSatisfy({ assignment[$0] == target }),
              allIslands.filter({ $0.spaceID == source || $0.spaceID == target }) == receipt.after else { return false }
        allIslands.removeAll { $0.spaceID == source || $0.spaceID == target }
        allIslands += receipt.before
        for id in receipt.ids { assignment[id] = source }
        if let last = lastSelected[target], receipt.ids.contains(last) { lastSelected[target] = nil }
        save()
        return true
    }

    public func moveSelection(_ ids: Set<UUID>, from source: UUID, to target: UUID) {
        guard source != target, space(source) != nil, space(target) != nil else { return }
        let picked = ids.filter { assignment[$0] == source }
        guard !picked.isEmpty else { return }
        for index in allIslands.indices where allIslands[index].spaceID == source {
            if allIslands[index].members.isSubset(of: picked) {
                allIslands[index].spaceID = target
            } else {
                allIslands[index].members.subtract(picked)
            }
        }
        for id in picked { assignment[id] = target }
        if let last = lastSelected[source], picked.contains(last) { lastSelected[source] = nil }
        save()
    }

    /// Restore only the lost membership, keeping later renames and collapse choices.
    public func restoreMembership(_ batch: TabCloseBatch, store: TabStore) {
        guard batch.profileID == owner, space(batch.spaceID) != nil else { return }
        let live = Set(visibleTabs(in: store).map(\.id))
        guard batch.ids.isSubset(of: live) else { return }
        for id in batch.ids { assignment[id] = batch.spaceID }
        for island in batch.islands {
            if let i = allIslands.firstIndex(where: { $0.id == island.id && $0.spaceID == batch.spaceID }) {
                allIslands[i].members.formUnion(island.members)
            } else {
                let reused = allIslands.contains { $0.id == island.id }
                let restored = TabIsland(id: reused ? UUID() : island.id, name: island.name,
                                         spaceID: batch.spaceID, members: island.members, collapsed: island.collapsed)
                let position = batch.islandPositions[island.id] ?? Int.max
                let peers = allIslands.indices.filter { allIslands[$0].spaceID == batch.spaceID }
                allIslands.insert(restored, at: position < peers.count ? peers[position] : allIslands.count)
            }
        }
        save()
    }
}
