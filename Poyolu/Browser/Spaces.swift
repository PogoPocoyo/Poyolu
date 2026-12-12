import Foundation
import Observation

/// Arc-style spaces: named, coloured groups of normal tabs. Private tabs
/// live in their own Private section instead. Each tab belongs to the space
/// that was open when it first appeared.
@MainActor
@Observable
final class SpaceStore {
    struct Space: Codable, Identifiable, Equatable {
        var id: UUID
        var name: String
        /// Hue in degrees (0–360) for the space's colour.
        var hue: Double
        /// Set once the person picks a colour for the group: the Haze
        /// background then takes the group's colour.
        var tinted: Bool? = nil
    }

    private struct Saved: Codable {
        var spaces: [Space]
        var currentID: UUID
        var assignment: [UUID: UUID]
        var lastSelected: [UUID: UUID]
    }

    private(set) var spaces: [Space]
    private(set) var currentID: UUID
    private(set) var assignment: [UUID: UUID]
    /// The tab last selected in each space, to return to it.
    private var lastSelected: [UUID: UUID]

    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "poyolu.spaces.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Saved.self, from: data), !saved.spaces.isEmpty {
            spaces = saved.spaces
            currentID = saved.spaces.contains { $0.id == saved.currentID } ? saved.currentID : saved.spaces[0].id
            assignment = saved.assignment
            lastSelected = saved.lastSelected
        } else {
            let personal = Space(id: UUID(), name: "Personal", hue: 12)
            spaces = [personal,
                      Space(id: UUID(), name: "Work", hue: 212),
                      Space(id: UUID(), name: "Travel", hue: 168)]
            currentID = personal.id
            assignment = [:]
            lastSelected = [:]
        }
    }

    var current: Space { spaces.first { $0.id == currentID } ?? spaces[0] }

    func space(_ id: UUID) -> Space? { spaces.first { $0.id == id } }

    /// The space a normal tab belongs to (the current one until it is adopted).
    func spaceID(for tabID: UUID) -> UUID { assignment[tabID] ?? currentID }

    /// Gives every new normal tab the current space and forgets closed ones.
    func adopt(normalTabIDs: [UUID]) {
        var changed = false
        let live = Set(normalTabIDs)
        for id in normalTabIDs where assignment[id] == nil {
            assignment[id] = currentID
            changed = true
        }
        for id in assignment.keys where !live.contains(id) {
            assignment[id] = nil
            changed = true
        }
        if changed { save() }
    }

    func didSelect(tabID: UUID) {
        let space = spaceID(for: tabID)
        // Selecting tabs happens a lot; only touch state (and redraw views
        // that read it) when something actually changes.
        guard currentID != space || lastSelected[space] != tabID else { return }
        if currentID != space { currentID = space }
        lastSelected[space] = tabID
        save()
    }

    func lastSelectedTab(in spaceID: UUID) -> UUID? { lastSelected[spaceID] }

    func setCurrent(_ id: UUID) {
        guard spaces.contains(where: { $0.id == id }) else { return }
        currentID = id
        save()
    }

    func move(tabID: UUID, to spaceID: UUID) {
        assignment[tabID] = spaceID
        save()
    }

    @discardableResult
    func addSpace(named name: String) -> Space {
        let hues: [Double] = [12, 212, 168, 280, 40, 330, 100, 250]
        let used = Set(spaces.map(\.hue))
        let hue = hues.first { !used.contains($0) } ?? Double((spaces.count * 47) % 360)
        let space = Space(id: UUID(), name: name.isEmpty ? "Space \(spaces.count + 1)" : name, hue: hue)
        spaces.append(space)
        save()
        return space
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces[index].name = trimmed
        save()
    }

    /// Gives a space a chosen colour (a hue in degrees), or nil for none.
    func setHue(_ id: UUID, _ hue: Double?) {
        guard let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        if let hue { spaces[index].hue = hue }
        spaces[index].tinted = hue != nil
        save()
    }

    /// Removes a space; its tabs move to the first remaining space.
    func remove(_ id: UUID) {
        guard spaces.count > 1, let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces.remove(at: index)
        let fallback = spaces[0].id
        for (tab, space) in assignment where space == id { assignment[tab] = fallback }
        if currentID == id { currentID = fallback }
        lastSelected[id] = nil
        save()
    }

    private func save() {
        let saved = Saved(spaces: spaces, currentID: currentID, assignment: assignment, lastSelected: lastSelected)
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.key) }
    }
}
