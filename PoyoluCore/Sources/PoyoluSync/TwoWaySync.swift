import Foundation

// Two-way sync of Zen's bookmarks (the standard "bookmarks" collection) and
// Zen's Essentials (tab records in Zen's own "spaces" collection). The
// merging here is pure so it can be tested; SyncSession does the I/O.

// MARK: - Bookmarks

/// One record of the bookmarks collection: a bookmark, a folder, a
/// separator or something Poyolu only carries along (queries, livemarks).
public struct BookmarkNode: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case bookmark, folder, separator, other }

    public var id: String
    public var kind: Kind
    public var title: String
    public var url: String?
    public var parentID: String
    public var children: [String]
    /// The record as Zen wrote it (JSON), so fields Poyolu doesn't use
    /// (tags, keyword, dates) survive an edit made here.
    public var raw: String?

    public init(id: String, kind: Kind, title: String, url: String? = nil, parentID: String,
                children: [String] = [], raw: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.url = url
        self.parentID = parentID
        self.children = children
        self.raw = raw
    }

    /// The roots Firefox and Zen keep under "places", in the order shown.
    public static let rootIDs = ["toolbar", "menu", "unfiled", "mobile"]
    public static let rootTitles = ["toolbar": "Bookmarks Toolbar", "menu": "Bookmarks Menu",
                                    "unfiled": "Other Bookmarks", "mobile": "Mobile Bookmarks"]

    public var isRoot: Bool { id == "places" || Self.rootIDs.contains(id) }

    /// Compares what matters for sync (not the raw copy).
    public func sameContent(as other: BookmarkNode) -> Bool {
        kind == other.kind && title == other.title && url == other.url && parentID == other.parentID
            && (kind != .folder || children == other.children)
    }

    /// Reads decrypted records; tombstones are left out.
    public static func parse(_ objects: [[String: Any]]) -> [String: BookmarkNode] {
        var nodes: [String: BookmarkNode] = [:]
        for object in objects {
            guard let id = object["id"] as? String, object["deleted"] as? Bool != true else { continue }
            let type = object["type"] as? String ?? ""
            let kind: Kind = switch type {
            case "bookmark": .bookmark
            case "folder": .folder
            case "separator": .separator
            default: .other
            }
            let raw = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
                .map { String(decoding: $0, as: UTF8.self) }
            nodes[id] = BookmarkNode(id: id, kind: kind,
                                     title: object["title"] as? String ?? Self.rootTitles[id] ?? "",
                                     url: object["bmkUri"] as? String,
                                     parentID: object["parentid"] as? String ?? "places",
                                     children: object["children"] as? [String] ?? [], raw: raw)
        }
        return nodes
    }

    /// The record to upload, built on the original so unknown fields stay.
    public func cleartext(parentName: String) -> [String: Any] {
        var object = raw.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        object["id"] = id
        object["parentid"] = parentID
        object["parentName"] = parentName
        object["title"] = title
        switch kind {
        case .bookmark:
            object["type"] = "bookmark"
            object["bmkUri"] = url ?? ""
            if object["tags"] == nil { object["tags"] = [String]() }
        case .folder:
            object["type"] = "folder"
            object["children"] = children
        case .separator:
            object["type"] = "separator"
        case .other:
            break
        }
        if object["dateAdded"] == nil { object["dateAdded"] = Int(Date().timeIntervalSince1970 * 1000) }
        return object
    }

    /// The records to upload for a merge: changed nodes (with their
    /// folder's name) and tombstones for deleted ones.
    public static func records(for result: BookmarkMergeResult) -> [[String: Any]] {
        result.upload.map { node in
            node.cleartext(parentName: result.merged[node.parentID]?.title ?? rootTitles[node.parentID] ?? "")
        } + result.tombstones.map { ["id": $0, "deleted": true] }
    }

    /// A new Sync id: 12 URL-safe characters, as Firefox makes them.
    public static func newID() -> String {
        let bytes = (0..<9).map { _ in UInt8.random(in: 0...255) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
    }
}

/// The result of merging the copy on this device with the server.
public struct BookmarkMergeResult: Equatable, Sendable {
    /// The tree both sides should have after this sync.
    public var merged: [String: BookmarkNode]
    /// Records to upload (changed or new here, or folders whose children
    /// had to be mended).
    public var upload: [BookmarkNode]
    /// Ids to delete on the server.
    public var tombstones: [String]
}

public enum BookmarkMerge {
    /// Three-way merge against the last state both sides agreed on.
    /// Changes on one side only win; when both sides changed the same
    /// item, the server (Zen) wins, except that an item deleted on one side
    /// but edited on the other is kept. Afterwards every folder lists
    /// exactly its children, so nothing is left orphaned.
    public static func merge(local: [String: BookmarkNode], changed: Set<String>, deleted: Set<String>,
                             server: [String: BookmarkNode], mirror: [String: BookmarkNode]) -> BookmarkMergeResult {
        var merged: [String: BookmarkNode] = [:]
        var upload: [String: BookmarkNode] = [:]
        var tombstones: [String] = []
        let ids = Set(local.keys).union(server.keys).union(mirror.keys).union(deleted)
        for id in ids {
            let remote = server[id], base = mirror[id], mine = local[id]
            let serverChanged: Bool = switch (remote, base) {
            case (nil, nil): false
            case let (r?, b?): !r.sameContent(as: b)
            default: true
            }
            let localDeleted = deleted.contains(id)
            let localChanged = changed.contains(id) || localDeleted
            if localChanged && !serverChanged {
                if localDeleted {
                    if remote != nil, !(remote?.isRoot ?? false) { tombstones.append(id) }
                } else if let mine {
                    merged[id] = mine
                    upload[id] = mine
                }
            } else if let remote {
                // Server side wins (or nothing changed here).
                merged[id] = remote
            } else if serverChanged {
                // Deleted on the server: gone here too, unless edited here.
                if localChanged, !localDeleted, let mine { merged[id] = mine; upload[id] = mine }
            } else if let mine {
                merged[id] = mine
            }
        }
        // Mend parents: every node is listed by its parent folder, once.
        let tombstoned = Set(tombstones)
        for id in merged.keys.sorted() {
            guard let node = merged[id], node.id != "places" else { continue }
            if merged[node.parentID] == nil, node.parentID != "places" {
                // Its folder is gone: keep it in Other Bookmarks.
                merged[id]?.parentID = "unfiled"
                upload[id] = merged[id]
            }
        }
        for (id, folder) in merged where folder.kind == .folder {
            var listed = folder.children.filter { child in
                if let node = merged[child] { return node.parentID == id }
                // Gone: deleted on either side. An id Poyolu has never seen
                // (a record it didn't receive) is kept, never dropped.
                return !tombstoned.contains(child) && !deleted.contains(child)
                    && mirror[child] == nil && local[child] == nil
            }
            var seen = Set<String>()
            listed = listed.filter { seen.insert($0).inserted }
            let missing = merged.values.filter { $0.parentID == id && !seen.contains($0.id) }.map(\.id).sorted()
            listed += missing
            if listed != folder.children {
                merged[id]?.children = listed
                if let fixed = merged[id] { upload[id] = fixed }
            }
        }
        // Firefox's roots are never uploaded by Poyolu, only their children
        // lists when they changed.
        return BookmarkMergeResult(merged: merged,
                                   upload: upload.values.sorted { $0.id < $1.id },
                                   tombstones: tombstones.sorted())
    }
}

// MARK: - Zen Essentials

/// An Essential as Zen's Spaces engine syncs it: a tab record with
/// `essential: true`, listed in the layout record.
public struct ZenEssential: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var url: String
    public var title: String
    public var raw: String?

    public init(id: String, url: String, title: String, raw: String? = nil) {
        self.id = id
        self.url = url
        self.title = title
        self.raw = raw
    }

    public static let layoutID = "layout"

    /// The Essentials in a decrypted "spaces" collection, in Zen's order.
    public static func parse(_ objects: [[String: Any]]) -> (essentials: [ZenEssential], layout: [String: Any]?) {
        var tabs: [String: ZenEssential] = [:]
        var layout: [String: Any]?
        for object in objects where object["deleted"] as? Bool != true {
            guard let recordID = object["id"] as? String, let kind = object["kind"] as? String,
                  let data = object["data"] as? [String: Any] else { continue }
            if kind == "layout" { layout = object; continue }
            let id = data["tabId"] as? String ?? recordID
            guard kind == "tab", data["essential"] as? Bool == true, let url = data["url"] as? String else { continue }
            let raw = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
                .map { String(decoding: $0, as: UTF8.self) }
            tabs[id] = ZenEssential(id: id, url: url, title: data["title"] as? String ?? "", raw: raw)
        }
        var order: [String] = []
        if let data = layout?["data"] as? [String: Any], let groups = data["essentials"] as? [String: [String]] {
            for key in groups.keys.sorted() { order += groups[key] ?? [] }
        }
        order += tabs.keys.filter { !order.contains($0) }.sorted()
        return (order.compactMap { tabs[$0] }, layout)
    }

    /// The tab record for Zen's Spaces engine, built on Zen's own copy when
    /// there is one.
    public func cleartext() -> [String: Any] {
        var object = raw.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
        var data = object["data"] as? [String: Any] ?? [
            "icon": NSNull(), "containerGuid": NSNull(), "folderId": NSNull(), "staticLabel": NSNull(),
            "hasStaticIcon": false, "defaultContainer": false,
        ]
        data["tabId"] = id
        data["url"] = url
        data["title"] = title
        data["essential"] = true
        data["pinned"] = true
        data["workspaceUuid"] = NSNull()
        object["id"] = id
        object["kind"] = "tab"
        object["data"] = data
        return object
    }

    /// A new id for an Essential made here (Zen uses the tab's DOM id).
    public static func newID() -> String { "poyolu-" + UUID().uuidString.lowercased() }

    /// Zen's layout record with the Essentials list changed. Other groups
    /// (container-specific Essentials) and the Spaces order stay as they are.
    public static func layout(_ layout: [String: Any]?, adding: [String], removing: Set<String>) -> [String: Any] {
        var object = layout ?? ["id": layoutID, "kind": "layout", "data": ["spaces": [String](), "essentials": [String: [String]]()]]
        var data = object["data"] as? [String: Any] ?? [:]
        var groups = data["essentials"] as? [String: [String]] ?? [:]
        for key in groups.keys { groups[key]?.removeAll { removing.contains($0) } }
        let key = groups.keys.contains("default") || groups.isEmpty ? "default" : groups.keys.sorted()[0]
        for id in adding where !groups.values.contains(where: { $0.contains(id) }) {
            groups[key, default: []].append(id)
        }
        data["essentials"] = groups
        if data["spaces"] == nil { data["spaces"] = [String]() }
        object["id"] = layoutID
        object["kind"] = "layout"
        object["data"] = data
        return object
    }
}

/// What to do with Essentials after comparing this device, Zen and the
/// last agreed state.
public struct EssentialsMergeResult: Equatable, Sendable {
    /// Essentials Zen added: pin them here.
    public var addHere: [ZenEssential]
    /// Essentials Zen removed: unpin them here (by Zen id).
    public var removeHere: [String]
    /// Essentials to write to Zen (new or changed here).
    public var upload: [ZenEssential]
    /// Essentials removed here: delete from Zen.
    public var removeThere: [String]
    /// The agreed state after this sync.
    public var mirror: [ZenEssential]
}

public enum EssentialsMerge {
    /// `local` is this device's pinned tabs as Essentials (with their Zen
    /// ids; new ones have fresh ids not in the mirror).
    public static func merge(local: [ZenEssential], server: [ZenEssential], mirror: [ZenEssential]) -> EssentialsMergeResult {
        let serverByID = Dictionary(server.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mirrorByID = Dictionary(mirror.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result = EssentialsMergeResult(addHere: [], removeHere: [], upload: [], removeThere: [], mirror: [])
        var agreed: [String: ZenEssential] = [:]
        for essential in server {
            let base = mirrorByID[essential.id]
            if let mine = localByID[essential.id] {
                // On both sides: a change here wins only if Zen didn't change it.
                if let base, base.url == essential.url, mine.url != essential.url || mine.title != essential.title {
                    var update = essential
                    update.url = mine.url
                    update.title = mine.title
                    result.upload.append(update)
                    agreed[essential.id] = update
                } else {
                    agreed[essential.id] = essential
                }
            } else if base != nil {
                // Removed here since the last sync.
                result.removeThere.append(essential.id)
            } else {
                // New in Zen.
                result.addHere.append(essential)
                agreed[essential.id] = essential
            }
        }
        for mine in local where serverByID[mine.id] == nil {
            if mirrorByID[mine.id] != nil {
                // Removed in Zen since the last sync.
                result.removeHere.append(mine.id)
            } else {
                result.upload.append(mine)
                agreed[mine.id] = mine
            }
        }
        let order = server.map(\.id) + local.map(\.id)
        var seen = Set<String>()
        result.mirror = order.filter { seen.insert($0).inserted }.compactMap { agreed[$0] }
        return result
    }
}
