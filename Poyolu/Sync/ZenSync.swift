import Foundation
import Observation
import PoyoluCore
import PoyoluSync

/// Two-way sync with Zen of bookmarks (with folders) and Essentials.
///
/// Bookmarks: a copy of the account's bookmark tree, edited here and merged
/// with the server on every Sync refresh (changes on one side win; when
/// both sides changed the same item, Zen's version wins).
/// Essentials: Poyolu's pinned tabs. Pinning or unpinning here adds or
/// removes the Essential in Zen, and the other way round.
///
/// Safety: the server's data is backed up on this device before Poyolu
/// first writes to it; a sync that would delete more than a few items in
/// Zen waits for a yes; every write is refused by the server if Zen wrote
/// in the meantime (it's retried on the next refresh).
@MainActor
@Observable
final class ZenSyncStore {
    // MARK: Bookmarks state

    private(set) var nodes: [String: BookmarkNode] = [:]
    @ObservationIgnored private var mirror: [String: BookmarkNode] = [:]
    @ObservationIgnored private var changed: Set<String> = []
    @ObservationIgnored private var deleted: Set<String> = []
    @ObservationIgnored private var editRevisions: [String: UUID] = [:]
    @ObservationIgnored private var accountGeneration = UUID()

    // MARK: Essentials state

    /// Zen's identity for each pinned tab: frozen at pin time, as in Zen.
    struct Link: Codable, Equatable {
        var zenID: String
        var url: URL
        var title: String
    }
    @ObservationIgnored private var links: [UUID: Link] = [:]
    @ObservationIgnored private var essentialsMirror: [ZenEssential] = []

    // MARK: Status

    private(set) var lastSynced: Date?
    private(set) var lastError: String?
    private(set) var isSyncing = false
    /// Set when a sync would delete more than `deleteLimit` items in Zen.
    private(set) var pendingDeletion: PendingDeletion?

    struct PendingDeletion: Equatable {
        var bookmarks: Int
        var essentials: Int
    }

    static let deleteLimit = 3

    /// Asks for a Sync refresh (set by the app). Called shortly after an edit.
    @ObservationIgnored var requestSync: (@MainActor () -> Void)?
    @ObservationIgnored private var allowDeletesOnce = false
    @ObservationIgnored private var applyingRemote = false
    @ObservationIgnored private var debounce: Task<Void, Never>?
    @ObservationIgnored private let store: StateStore

    private static let file = "zen-sync.json"
    private struct Saved: Codable {
        var nodes: [String: BookmarkNode]
        var mirror: [String: BookmarkNode]
        var changed: Set<String>
        var deleted: Set<String>
        var links: [UUID: Link]
        var essentialsMirror: [ZenEssential]
        var lastSynced: Date?
    }

    init(store: StateStore) {
        self.store = store
        if let saved = store.load(Saved.self, from: Self.file) {
            nodes = saved.nodes
            mirror = saved.mirror
            changed = saved.changed
            deleted = saved.deleted
            links = saved.links
            essentialsMirror = saved.essentialsMirror
            lastSynced = saved.lastSynced
        }
    }

    private func save() {
        try? store.save(Saved(nodes: nodes, mirror: mirror, changed: changed, deleted: deleted, links: links,
                              essentialsMirror: essentialsMirror, lastSynced: lastSynced),
                        to: Self.file)
    }

    var hasBookmarks: Bool { !nodes.isEmpty }

    /// Forgets everything from the account (on sign-out).
    func signedOut() {
        accountGeneration = UUID()
        editRevisions.removeAll()
        allowDeletesOnce = false
        debounce?.cancel()
        nodes = [:]
        mirror = [:]
        changed = []
        deleted = []
        links = [:]
        essentialsMirror = []
        lastSynced = nil
        lastError = nil
        pendingDeletion = nil
        save()
    }

    // MARK: - Reading the tree

    /// The top-level folders, as Zen shows them.
    var roots: [BookmarkNode] {
        BookmarkNode.rootIDs.compactMap { id in
            guard let node = nodes[id] else { return nil }
            // Mobile Bookmarks only when it has something in it.
            return id == "mobile" && children(of: id).isEmpty ? nil : node
        }
    }

    /// A folder's bookmarks and folders, in Zen's order (separators and
    /// items Poyolu can't show are left out).
    func children(of folderID: String) -> [BookmarkNode] {
        guard let folder = nodes[folderID] else { return [] }
        var listed = folder.children.compactMap { nodes[$0] }
        let known = Set(folder.children)
        listed += nodes.values.filter { $0.parentID == folderID && !known.contains($0.id) }.sorted { $0.title < $1.title }
        return listed.filter { $0.kind == .bookmark || $0.kind == .folder }
    }

    func node(_ id: String) -> BookmarkNode? { nodes[id] }

    func title(of node: BookmarkNode) -> String {
        if node.isRoot { return BookmarkNode.rootTitles[node.id] ?? node.title }
        return node.title.isEmpty ? (node.url ?? "Untitled") : node.title
    }

    struct FolderEntry: Identifiable {
        var node: BookmarkNode
        var depth: Int
        var id: String { node.id }
    }

    /// Every folder, with its depth, for "Move to Folder".
    func folderTree() -> [FolderEntry] {
        var out: [FolderEntry] = []
        func walk(_ id: String, _ depth: Int) {
            guard let node = nodes[id] else { return }
            out.append(FolderEntry(node: node, depth: depth))
            for child in children(of: id) where child.kind == .folder { walk(child.id, depth + 1) }
        }
        for root in roots { walk(root.id, 0) }
        return out
    }

    func isBookmarked(_ url: URL?) -> Bool {
        guard let url else { return false }
        let key = url.absoluteString
        return nodes.values.contains { $0.kind == .bookmark && $0.url == key }
    }

    // MARK: - Editing (marked for the next sync)

    func addBookmark(url: URL, title: String, to folderID: String = "unfiled") {
        let parent = nodes[folderID]?.kind == .folder ? folderID : "unfiled"
        let node = BookmarkNode(id: BookmarkNode.newID(), kind: .bookmark,
                                title: title.isEmpty ? (url.host ?? url.absoluteString) : title,
                                url: url.absoluteString, parentID: parent)
        insert(node)
    }

    func addFolder(named name: String, to folderID: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, nodes[folderID]?.kind == .folder else { return }
        insert(BookmarkNode(id: BookmarkNode.newID(), kind: .folder, title: trimmed, parentID: folderID))
    }

    private func insert(_ node: BookmarkNode) {
        if nodes[node.parentID] == nil {
            // Other Bookmarks doesn't exist yet on a brand-new account.
            nodes[node.parentID] = BookmarkNode(id: node.parentID, kind: .folder,
                                                title: BookmarkNode.rootTitles[node.parentID] ?? "", parentID: "places")
        }
        nodes[node.id] = node
        nodes[node.parentID]?.children.append(node.id)
        markChanged([node.id, node.parentID])
    }

    func rename(_ id: String, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let node = nodes[id], !node.isRoot else { return }
        nodes[id]?.title = trimmed
        markChanged([id])
    }

    func move(_ id: String, to folderID: String) {
        guard let node = nodes[id], !node.isRoot, node.parentID != folderID,
              nodes[folderID]?.kind == .folder, !isInside(folderID, id) else { return }
        nodes[node.parentID]?.children.removeAll { $0 == id }
        nodes[id]?.parentID = folderID
        nodes[folderID]?.children.append(id)
        markChanged([id, node.parentID, folderID])
    }

    /// True if `folderID` is `id` or inside it (a folder can't move into itself).
    private func isInside(_ folderID: String, _ id: String) -> Bool {
        var current: String? = folderID
        while let step = current, step != "places" {
            if step == id { return true }
            current = nodes[step]?.parentID
        }
        return false
    }

    /// Deletes a bookmark, or a folder with everything in it.
    func remove(_ id: String) {
        guard let node = nodes[id], !node.isRoot else { return }
        var gone: [String] = []
        func collect(_ id: String) {
            gone.append(id)
            for child in nodes[id]?.children ?? [] { collect(child) }
            for orphan in nodes.values where orphan.parentID == id && !gone.contains(orphan.id) { collect(orphan.id) }
        }
        collect(id)
        nodes[node.parentID]?.children.removeAll { $0 == id }
        for item in gone {
            nodes[item] = nil
            changed.remove(item)
            deleted.insert(item)
            editRevisions[item] = UUID()
        }
        markChanged([node.parentID])
    }

    private func markChanged(_ ids: [String]) {
        changed.formUnion(ids)
        for id in ids { editRevisions[id] = UUID() }
        save()
        localChanged()
    }

    /// Something was edited here: sync soon (once edits pause).
    func localChanged() {
        guard !applyingRemote else { return }
        debounce?.cancel()
        debounce = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.requestSync?()
        }
    }

    // MARK: - Essentials ↔ pinned tabs

    /// Zen's identity for a pinned tab, made (and frozen) the first time.
    private func link(for tab: TabRecord, server: [ZenEssential]) -> Link? {
        if let link = links[tab.id] { return link }
        guard let url = tab.url, AddressResolver.isStorableWebURL(url) else { return nil }
        // The same page is already an Essential in Zen: adopt it rather
        // than make a duplicate.
        let taken = Set(links.values.map(\.zenID))
        let key = Self.matchKey(url.absoluteString)
        let match = server.first { !taken.contains($0.id) && Self.matchKey($0.url) == key }
        let link = Link(zenID: match?.id ?? ZenEssential.newID(), url: url,
                        title: tab.title.isEmpty ? (url.host ?? "") : tab.title)
        links[tab.id] = link
        return link
    }

    private static func matchKey(_ url: String) -> String {
        guard var components = URLComponents(string: url) else { return url }
        components.scheme = "https"
        components.fragment = nil
        var host = components.host?.lowercased() ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        components.host = host
        var key = components.string ?? url
        if key.hasSuffix("/") { key.removeLast() }
        return key
    }

    // MARK: - Sync

    /// Called after every Sync refresh, with fresh tokens.
    func sync(session: SyncSession, browser: BrowserModel) async {
        guard !isSyncing else { return }
        isSyncing = true
        let generation = accountGeneration
        defer { isSyncing = false }
        let allowDeletes = allowDeletesOnce
        allowDeletesOnce = false
        do {
            var pending = PendingDeletion(bookmarks: 0, essentials: 0)
            pending.bookmarks = try await syncBookmarks(session, allowDeletes: allowDeletes, generation: generation)
            pending.essentials = try await syncEssentials(session, browser: browser, allowDeletes: allowDeletes, generation: generation)
            try checkCurrent(generation)
            pendingDeletion = pending.bookmarks + pending.essentials > 0 ? pending : nil
            lastSynced = Date()
            lastError = nil
        } catch is CancellationError {
            return
        } catch SyncStorageError.modifiedOnServer {
            guard accountGeneration == generation, !Task.isCancelled else { return }
            // Zen wrote while Poyolu was merging: nothing was overwritten;
            // the next refresh merges again.
            lastError = nil
        } catch {
            guard accountGeneration == generation else { return }
            lastError = (error as? CustomStringConvertible)?.description ?? error.localizedDescription
        }
        save()
        // Edited while this sync ran: send those too.
        if lastError == nil, pendingDeletion == nil, !changed.isEmpty || !deleted.isEmpty { localChanged() }
    }

    private func checkCurrent(_ generation: UUID) throws {
        try Task.checkCancellation()
        guard accountGeneration == generation else { throw CancellationError() }
    }

    /// Returns how many deletions are waiting for a yes (0 if none).
    private func syncBookmarks(_ session: SyncSession, allowDeletes: Bool, generation: UUID) async throws -> Int {
        let fetched = try await session.fetchBookmarks()
        try checkCurrent(generation)
        let changedNow = changed, deletedNow = deleted, sentRevisions = editRevisions
        let result = BookmarkMerge.merge(local: nodes, changed: changedNow, deleted: deletedNow,
                                         server: fetched.nodes, mirror: mirror)
        if result.tombstones.count > Self.deleteLimit && !allowDeletes { return result.tombstones.count }
        let hasLocalEdits = !changedNow.isEmpty || !deletedNow.isEmpty
        if hasLocalEdits && (!result.upload.isEmpty || !result.tombstones.isEmpty) {
            try backUpIfNeeded(bookmarks: fetched.nodes)
            _ = try await session.writeBookmarks(result, since: fetched.modified)
        }
        // Keep edits made while this sync was running for the next one.
        try checkCurrent(generation)
        let editedMeanwhile = SyncEditRevisions.remaining(changed, sent: changedNow, current: editRevisions, captured: sentRevisions)
        let deletedMeanwhile = SyncEditRevisions.remaining(deleted, sent: deletedNow, current: editRevisions, captured: sentRevisions)
        let current = nodes
        var merged = result.merged
        for id in editedMeanwhile { merged[id] = current[id] }
        for id in deletedMeanwhile { merged[id] = nil }
        applyingRemote = true
        nodes = merged
        applyingRemote = false
        mirror = result.merged
        changed = editedMeanwhile
        deleted = deletedMeanwhile
        editRevisions = editRevisions.filter { editedMeanwhile.contains($0.key) || deletedMeanwhile.contains($0.key) }
        return 0
    }

    private func syncEssentials(_ session: SyncSession, browser: BrowserModel, allowDeletes: Bool, generation: UUID) async throws -> Int {
        let fetched = try await session.fetchEssentials()
        try checkCurrent(generation)
        // Pinned tabs that no longer exist lose their link.
        let pinned = browser.pinnedTabs
        links = links.filter { id, _ in pinned.contains { $0.id == id } }
        let local = pinned.compactMap { tab -> ZenEssential? in
            guard let link = link(for: tab, server: fetched.essentials) else { return nil }
            return ZenEssential(id: link.zenID, url: link.url.absoluteString, title: link.title)
        }
        let result = EssentialsMerge.merge(local: local, server: fetched.essentials, mirror: essentialsMirror)
        if result.removeThere.count > Self.deleteLimit && !allowDeletes { return result.removeThere.count }
        if !result.upload.isEmpty || !result.removeThere.isEmpty {
            try backUpIfNeeded(essentials: fetched.essentials)
            _ = try await session.writeEssentials(result, layout: fetched.layout, since: fetched.modified)
        }
        try checkCurrent(generation)
        applyingRemote = true
        defer { applyingRemote = false }
        // Zen removed these: unpin and close them here.
        for zenID in result.removeHere {
            guard let tabID = links.first(where: { $0.value.zenID == zenID })?.key else { continue }
            links[tabID] = nil
            browser.removePinnedTab(tabID)
        }
        // Zen added these: open them as pinned tabs (loaded when opened).
        for essential in result.addHere {
            guard let url = URL(string: essential.url), AddressResolver.isStorableWebURL(url) else { continue }
            let tabID = browser.addPinnedTab(url: url, title: essential.title)
            links[tabID] = Link(zenID: essential.id, url: url, title: essential.title)
        }
        essentialsMirror = result.mirror
        return 0
    }

    // MARK: - Asking before deleting in Zen

    func confirmDeletion() {
        pendingDeletion = nil
        allowDeletesOnce = true
        requestSync?()
    }

    /// Keeps the items in Zen: bookmarks deleted here come back, and
    /// Essentials unpinned here are pinned again on the next sync.
    func keepInZen() {
        pendingDeletion = nil
        for id in deleted {
            if let node = mirror[id] { nodes[id] = node }
        }
        deleted = []
        let pinnedIDs = Set(links.values.map(\.zenID))
        essentialsMirror.removeAll { !pinnedIDs.contains($0.id) }
        save()
        requestSync?()
    }

    // MARK: - Backup

    /// Before the first write, keeps what the server had on this device
    /// (zen-backup-*.json next to Poyolu's other files).
    private func backUpIfNeeded(bookmarks: [String: BookmarkNode]? = nil, essentials: [ZenEssential]? = nil) throws {
        if let bookmarks, !FileManager.default.fileExists(atPath: backupURL("bookmarks").path) {
            try store.save(bookmarks, to: "zen-backup-bookmarks.json")
        }
        if let essentials, !FileManager.default.fileExists(atPath: backupURL("essentials").path) {
            try store.save(essentials, to: "zen-backup-essentials.json")
        }
    }

    private func backupURL(_ name: String) -> URL {
        store.directory.appendingPathComponent("zen-backup-\(name).json")
    }
}
