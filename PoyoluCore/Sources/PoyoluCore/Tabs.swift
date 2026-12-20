import Foundation

/// Whether a tab belongs to normal browsing or to Private browsing.
public enum BrowsingMode: String, Codable, CaseIterable, Sendable {
    case normal
    case `private`

    public var displayName: String {
        switch self {
        case .normal: return "Normal"
        case .private: return "Private"
        }
    }
}

/// One open tab. `url == nil` means the tab shows the Essentials page.
public struct TabRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var url: URL?
    public var title: String
    public let mode: BrowsingMode
    /// Immutable for the tab's lifetime. nil means WebKit's default normal
    /// store; a Private tab can never acquire a normal store identifier.
    public let profileID: UUID?

    public init(id: UUID = UUID(), url: URL? = nil, title: String = "", mode: BrowsingMode, profileID: UUID? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.mode = mode
        self.profileID = mode == .normal ? profileID : nil
    }

    public var isPrivate: Bool { mode == .private }

    /// Title for cards and lists: the page title, else the site, else "Essentials".
    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let host = AddressResolver.displayHost(for: url)
        return host.isEmpty ? (url == nil ? "Essentials" : (url?.absoluteString ?? "")) : host
    }
}

/// The set of open tabs and which one is selected. Pure value type: the app
/// layers live web views on top of it, keyed by `TabRecord.id`.
public struct TabStore: Equatable, Sendable {
    public private(set) var tabs: [TabRecord]
    public private(set) var selectedID: UUID?
    /// The most recently selected normal tab. Used to resume normal browsing
    /// after the app quits while a Private tab was selected.
    public private(set) var lastNormalSelectedID: UUID?

    public init(tabs: [TabRecord] = [], selectedID: UUID? = nil) {
        self.tabs = tabs
        self.selectedID = tabs.contains(where: { $0.id == selectedID }) ? selectedID : nil
        if let selected = self.selected, selected.mode == .normal {
            lastNormalSelectedID = selected.id
        }
    }

    public var selected: TabRecord? {
        guard let selectedID else { return nil }
        return tabs.first { $0.id == selectedID }
    }

    public func tab(_ id: UUID) -> TabRecord? {
        tabs.first { $0.id == id }
    }

    public func tabs(in mode: BrowsingMode) -> [TabRecord] {
        tabs.filter { $0.mode == mode }
    }

    /// Enters the blank Incognito start page without reopening any website.
    /// Keep the last normal tab intact so the user can return to it later.
    public mutating func showPrivateStartPage() {
        if selected?.isPrivate == true && selected?.url == nil { return }
        if let blank = tabs.last(where: { $0.isPrivate && $0.url == nil }) {
            select(blank.id)
        } else {
            open(mode: .private)
        }
    }

    /// Opens a tab. It is placed after `sourceID` when given (links opened from
    /// a page stay next to it), otherwise at the end of its mode's tabs.
    @discardableResult
    public mutating func open(url: URL? = nil, title: String = "", mode: BrowsingMode,
                              after sourceID: UUID? = nil, select: Bool = true,
                              id: UUID = UUID(), profileID: UUID? = nil) -> TabRecord {
        let tab = TabRecord(id: id, url: url, title: title, mode: mode, profileID: profileID)
        if let sourceID, let index = tabs.firstIndex(where: { $0.id == sourceID }) {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
        if select { self.select(tab.id) }
        return tab
    }

    /// Opens `url` in a new tab that inherits the source tab's mode.
    /// Returns nil when the source tab no longer exists.
    @discardableResult
    public mutating func openLink(_ url: URL, title: String = "", from sourceID: UUID,
                                  select: Bool = true, id: UUID = UUID()) -> TabRecord? {
        guard let source = tab(sourceID) else { return nil }
        return open(url: url, title: title, mode: source.mode, after: sourceID, select: select, id: id, profileID: source.profileID)
    }

    /// Insert the complete batch once, preserving the order of any Private tabs.
    mutating func appendNormalPages(_ pages: [TabRecord], selected: UUID?) {
        guard !pages.isEmpty, pages.allSatisfy({ !$0.isPrivate }) else { return }
        let index = tabs.lastIndex(where: { !$0.isPrivate }).map { $0 + 1 } ?? tabs.endIndex
        tabs.insert(contentsOf: pages, at: index)
        if let selected { select(selected) }
    }

    public mutating func select(_ id: UUID) {
        guard let tab = tab(id) else { return }
        selectedID = id
        if tab.mode == .normal { lastNormalSelectedID = id }
    }

    /// Records a navigation or title change reported by the tab's web view.
    public mutating func update(_ id: UUID, url: URL?, title: String?) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if let url { tabs[index].url = url }
        if let title { tabs[index].title = title }
    }

    /// Closes a tab. If it was selected, the neighbour in the same mode is
    /// selected; if that mode has no tabs left, selection moves to the other
    /// mode's last tab, or to nothing.
    public mutating func close(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let closed = tabs.remove(at: index)
        if lastNormalSelectedID == id { lastNormalSelectedID = nil }
        guard selectedID == id else { return }
        selectedID = nil

        // Find the first neighbour on the right, or the last on the left,
        // without building a temporary array of every same-mode tab.
        if let next = tabs[index...].first(where: { $0.mode == closed.mode })
            ?? tabs[..<index].last(where: { $0.mode == closed.mode }) {
            select(next.id)
        } else if let other = tabs.last {
            select(other.id)
        }
    }

    /// Moves a tab to just before another tab (or to the end of the list
    /// when `targetID` is nil), as when a card is dragged in the tab grid.
    public mutating func move(_ id: UUID, before targetID: UUID?) {
        guard id != targetID, let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs.remove(at: from)
        if let targetID, let to = tabs.firstIndex(where: { $0.id == targetID }) {
            tabs.insert(tab, at: to)
        } else {
            tabs.append(tab)
        }
    }

    /// Closes every tab in `mode`, e.g. all Private tabs.
    public mutating func closeAll(in mode: BrowsingMode) {
        // For small lists, a second collection costs more than it saves.
        guard tabs.count >= 256 else {
            for tab in tabs(in: mode) { close(tab.id) }
            return
        }
        guard tabs.contains(where: { $0.mode == mode }) else { return }
        // IDs supplied by clients can repeat. Preserve the original first-ID
        // semantics for those inputs rather than filtering the wrong records.
        var ids = Set<UUID>(minimumCapacity: tabs.count)
        guard tabs.allSatisfy({ ids.insert($0.id).inserted }) else {
            for tab in tabs(in: mode) { close(tab.id) }
            return
        }

        let removingSelection = selected?.mode == mode
        // A bulk close ultimately selects the last surviving tab if the
        // selected tab is removed. There is no need to select intermediate
        // neighbours or shift the array once per removed tab.
        tabs.removeAll { $0.mode == mode }
        if mode == .normal { lastNormalSelectedID = nil }
        if removingSelection {
            let fallback = tabs.last
            selectedID = fallback?.id
            if fallback?.mode == .normal { lastNormalSelectedID = fallback?.id }
        }
    }

    /// Replaces all normal tabs, keeping Private tabs as they are. Used when a
    /// backup is restored.
    public mutating func replaceNormalTabs(with newTabs: [TabRecord], selecting newSelection: UUID?) {
        let wasPrivateSelected = selected?.mode == .private
        let privateTabs = tabs(in: .private)
        tabs = newTabs.filter { $0.mode == .normal } + privateTabs
        lastNormalSelectedID = nil
        if let newSelection, tab(newSelection)?.mode == .normal {
            lastNormalSelectedID = newSelection
            if !wasPrivateSelected { selectedID = newSelection }
        } else if let first = tabs(in: .normal).first {
            lastNormalSelectedID = first.id
            if !wasPrivateSelected { selectedID = first.id }
        } else if !wasPrivateSelected {
            selectedID = nil
        }
    }
}

extension TabStore {
    /// Close a whole batch in one mutation. No intermediate tab needs to load.
    public mutating func closeBatch(_ batch: TabCloseBatch, assignment: [UUID: UUID]) {
        let ids = batch.ids
        tabs.removeAll { !$0.isPrivate && $0.profileID == batch.profileID &&
            assignment[$0.id] == batch.spaceID && ids.contains($0.id) }
        if let lastNormalSelectedID, ids.contains(lastNormalSelectedID) { self.lastNormalSelectedID = nil }
        guard let selectedID, ids.contains(selectedID) else { return }
        if let next = tabs.last(where: { !$0.isPrivate && $0.profileID == batch.profileID &&
                                         assignment[$0.id] == batch.spaceID }) {
            select(next.id)
        } else {
            open(mode: .normal, id: batch.placeholder ?? UUID(), profileID: batch.profileID)
        }
    }

    /// Merge instead of rolling back the entire store. New tabs and subsequent
    /// navigations survive Undo, including a previously empty fallback tab.
    @discardableResult
    public mutating func undoBatch(_ batch: TabCloseBatch, profileID: UUID?,
                                   assignment: [UUID: UUID]) -> Bool {
        guard batch.profileID == profileID, selected?.isPrivate != true,
              batch.ids.isDisjoint(with: tabs.map(\.id)) else { return false }
        let kept = tabs.filter { tab in
            !(tab.id == batch.placeholder && tab.url == nil && !tab.isPrivate &&
                tab.profileID == profileID && assignment[tab.id] == batch.spaceID)
        }
        var merged = [TabRecord]()
        merged.reserveCapacity(kept.count + batch.pages.count)
        var cursor = 0
        for (position, page) in zip(batch.positions, batch.pages) {
            while merged.count < position && cursor < kept.count {
                merged.append(kept[cursor])
                cursor += 1
            }
            merged.append(page)
        }
        merged.append(contentsOf: kept[cursor...])
        tabs = merged
        if let id = batch.selected { select(id) }
        return true
    }

    /// Private selection has no recovery buffer.
    public mutating func closePrivateSelection(_ ids: Set<UUID>) {
        let selectedWasClosed = selected.map { $0.isPrivate && ids.contains($0.id) } ?? false
        tabs.removeAll { $0.isPrivate && ids.contains($0.id) }
        if selectedWasClosed {
            if let last = tabs.last(where: { $0.isPrivate }) { select(last.id) }
            else { open(mode: .private) }
        }
    }
}
