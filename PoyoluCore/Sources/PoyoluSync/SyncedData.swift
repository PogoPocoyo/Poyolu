import Foundation

// MARK: - Devices and their open tabs (Firefox "clients" and "tabs" collections)

public struct RemoteTab: Equatable, Hashable, Sendable, Identifiable {
    public var title: String
    public var url: String
    public var lastUsed: Date?
    public var id: String { url }

    public init(title: String, url: String, lastUsed: Date? = nil) {
        self.title = title
        self.url = url
        self.lastUsed = lastUsed
    }
}

public struct SyncedDevice: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var type: String
    /// When the device last uploaded its tabs.
    public var modified: Date
    public var tabs: [RemoteTab]

    public init(id: String, name: String, type: String, modified: Date, tabs: [RemoteTab]) {
        self.id = id
        self.name = name
        self.type = type
        self.modified = modified
        self.tabs = tabs
    }
}

public enum RemoteTabsParser {
    /// Builds devices from the decrypted "clients" and "tabs" collections.
    /// Only web URLs are kept; the device's own name from "tabs" is used if
    /// it has no clients record.
    public static func devices(clients: [[String: Any]], tabs: [(record: SyncRecord, object: [String: Any])],
                               excludingClientID: String? = nil) -> [SyncedDevice] {
        var clientInfo: [String: (name: String, type: String)] = [:]
        for client in clients {
            guard let id = client["id"] as? String else { continue }
            clientInfo[id] = (client["name"] as? String ?? "Device", client["type"] as? String ?? "desktop")
        }
        return tabs.compactMap { item -> SyncedDevice? in
            guard let id = item.object["id"] as? String, id != excludingClientID else { return nil }
            let info = clientInfo[id]
            let list = (item.object["tabs"] as? [[String: Any]] ?? []).compactMap { tab -> RemoteTab? in
                guard let url = (tab["urlHistory"] as? [String])?.first, isWebURL(url) else { return nil }
                let lastUsed = (tab["lastUsed"] as? Double).map { Date(timeIntervalSince1970: $0) }
                return RemoteTab(title: tab["title"] as? String ?? url, url: url, lastUsed: lastUsed)
            }
            return SyncedDevice(id: id, name: info?.name ?? item.object["clientName"] as? String ?? "Device",
                                type: info?.type ?? "desktop",
                                modified: Date(timeIntervalSince1970: item.record.modified), tabs: list)
        }
        .sorted { $0.modified > $1.modified }
    }

    static func isWebURL(_ string: String) -> Bool {
        guard let scheme = URL(string: string)?.scheme?.lowercased() else { return false }
        return scheme == "https" || scheme == "http"
    }
}

// MARK: - Zen spaces (the "spaces" collection written by Zen's Spaces engine)

public struct ZenTab: Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var url: String
    public var title: String
    public var spaceID: String?
    public var folderName: String?
    public var isEssential: Bool
    public var isPinned: Bool

    public init(id: String, url: String, title: String, spaceID: String?, folderName: String? = nil,
                isEssential: Bool, isPinned: Bool) {
        self.id = id
        self.url = url
        self.title = title
        self.spaceID = spaceID
        self.folderName = folderName
        self.isEssential = isEssential
        self.isPinned = isPinned
    }
}

public struct ZenSpace: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var icon: String?
    /// Tabs Zen synced as members of this space (pinned tabs, plus open tabs
    /// if the desktop has normal-tab sync turned on), in Zen's order.
    public var tabs: [ZenTab]

    public init(id: String, name: String, icon: String?, tabs: [ZenTab]) {
        self.id = id
        self.name = name
        self.icon = icon
        self.tabs = tabs
    }
}

public struct ZenSpacesSnapshot: Equatable, Sendable {
    public var spaces: [ZenSpace]
    /// Essentials synced from Zen. Kept apart from Poyolu's own Essentials.
    public var essentials: [ZenTab]

    public init(spaces: [ZenSpace] = [], essentials: [ZenTab] = []) {
        self.spaces = spaces
        self.essentials = essentials
    }

    public var isEmpty: Bool { spaces.isEmpty && essentials.isEmpty }

    /// Parses decrypted records of the "spaces" collection. Records Poyolu
    /// doesn't understand are ignored; nothing is inferred that Zen didn't say.
    public static func parse(_ records: [[String: Any]]) -> ZenSpacesSnapshot {
        var spaces: [String: (name: String, icon: String?, children: [String])] = [:]
        var tabs: [String: [String: Any]] = [:]
        var folders: [String: (name: String, children: [String])] = [:]
        var splits: [String: [String]] = [:]
        var layoutSpaces: [String] = []
        var layoutEssentials: [String] = []

        for record in records {
            guard let kind = record["kind"] as? String, let data = record["data"] as? [String: Any] else { continue }
            switch kind {
            case "space":
                guard let uuid = data["uuid"] as? String ?? record["id"] as? String else { continue }
                spaces[uuid] = (data["name"] as? String ?? "Space", data["icon"] as? String, data["children"] as? [String] ?? [])
            case "tab":
                guard let tabID = data["tabId"] as? String ?? record["id"] as? String else { continue }
                tabs[tabID] = data
            case "folder":
                guard let folderID = data["folderId"] as? String ?? record["id"] as? String else { continue }
                folders[folderID] = (data["name"] as? String ?? "Folder", data["children"] as? [String] ?? [])
            case "split":
                guard let splitID = data["splitId"] as? String ?? record["id"] as? String else { continue }
                splits[splitID] = data["tabs"] as? [String] ?? []
            case "layout":
                layoutSpaces = data["spaces"] as? [String] ?? []
                for (_, ids) in data["essentials"] as? [String: [String]] ?? [:] { layoutEssentials += ids }
            default:
                continue
            }
        }

        var folderNameByTab: [String: String] = [:]
        for (_, folder) in folders { for child in folder.children { folderNameByTab[child] = folder.name } }

        func makeTab(_ id: String) -> ZenTab? {
            guard let data = tabs[id], let url = data["url"] as? String, RemoteTabsParser.isWebURL(url) else { return nil }
            let title = (data["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (data["staticLabel"] as? String) ?? url
            return ZenTab(id: id, url: url, title: title, spaceID: data["workspaceUuid"] as? String,
                          folderName: (data["folderId"] as? String).flatMap { folders[$0]?.name } ?? folderNameByTab[id],
                          isEssential: data["essential"] as? Bool ?? false, isPinned: data["pinned"] as? Bool ?? false)
        }

        // Expand a child list: tabs, and the tabs inside folders and splits.
        func expand(_ ids: [String], depth: Int = 0) -> [String] {
            guard depth < 8 else { return [] }
            return ids.flatMap { id -> [String] in
                if tabs[id] != nil { return [id] }
                if let folder = folders[id] { return expand(folder.children, depth: depth + 1) }
                if let split = splits[id] { return expand(split, depth: depth + 1) }
                return []
            }
        }

        let order = layoutSpaces.filter { spaces[$0] != nil } + spaces.keys.filter { !layoutSpaces.contains($0) }.sorted()
        var placed = Set<String>()
        var result: [ZenSpace] = []
        for uuid in order {
            guard let space = spaces[uuid] else { continue }
            var ids = expand(space.children)
            // Tabs that name this space but aren't in its child list (order unknown) go last.
            ids += tabs.keys.filter { tabs[$0]?["workspaceUuid"] as? String == uuid && !ids.contains($0) }.sorted()
            let spaceTabs = ids.compactMap { id -> ZenTab? in
                guard let tab = makeTab(id), !tab.isEssential, tab.spaceID == nil || tab.spaceID == uuid else { return nil }
                placed.insert(id)
                return tab
            }
            result.append(ZenSpace(id: uuid, name: space.name, icon: space.icon, tabs: spaceTabs))
        }

        var essentialIDs = layoutEssentials
        essentialIDs += tabs.keys.filter { tabs[$0]?["essential"] as? Bool == true && !essentialIDs.contains($0) }.sorted()
        let essentials = essentialIDs.compactMap(makeTab).filter(\.isEssential)
        return ZenSpacesSnapshot(spaces: result, essentials: essentials)
    }
}

// MARK: - A device's tabs, grouped by space

public struct DeviceTabGroups: Equatable, Sendable {
    public struct SpaceTabs: Equatable, Sendable, Identifiable {
        public var space: ZenSpace
        /// The device's open tabs that belong to this space.
        public var openTabs: [RemoteTab]
        public var id: String { space.id }
    }

    public var spaces: [SpaceTabs]
    /// Open tabs whose space isn't known. Listed under the device, not guessed.
    public var otherTabs: [RemoteTab]

    /// Puts a device's open tabs into spaces only where Zen's own records
    /// say which space a URL belongs to, and only when that answer is unique.
    /// Everything else stays under the device.
    public static func group(_ device: SyncedDevice, spaces snapshot: ZenSpacesSnapshot) -> DeviceTabGroups {
        var spacesByURL: [String: Set<String>] = [:]
        for space in snapshot.spaces {
            for tab in space.tabs { spacesByURL[normalize(tab.url), default: []].insert(space.id) }
        }
        var bySpace: [String: [RemoteTab]] = [:]
        var other: [RemoteTab] = []
        for tab in device.tabs {
            if let owners = spacesByURL[normalize(tab.url)], owners.count == 1, let owner = owners.first {
                bySpace[owner, default: []].append(tab)
            } else {
                other.append(tab)
            }
        }
        return DeviceTabGroups(
            spaces: snapshot.spaces.map { SpaceTabs(space: $0, openTabs: bySpace[$0.id] ?? []) },
            otherTabs: other
        )
    }

    /// Compares URLs without their fragment.
    static func normalize(_ url: String) -> String {
        guard var components = URLComponents(string: url) else { return url }
        components.fragment = nil
        return components.string ?? url
    }
}

// MARK: - Sync status

public struct SyncStatus: Equatable, Codable, Sendable {
    public enum State: String, Codable, Sendable {
        case idle, syncing, failed
    }

    public var state: State
    public var lastSynced: Date?
    public var lastError: String?

    public init(state: State = .idle, lastSynced: Date? = nil, lastError: String? = nil) {
        self.state = state
        self.lastSynced = lastSynced
        self.lastError = lastError
    }
}
