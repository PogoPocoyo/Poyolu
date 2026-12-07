import Foundation

/// What Poyolu shows when it is launched from scratch.
public enum LaunchBehavior: String, Codable, CaseIterable, Sendable {
    /// Reopen the normal tab that was selected last (default).
    case resumeLastNormalTab
    /// Show the Essentials page. Normal tabs are still kept.
    case openEssentials

    public var displayName: String {
        switch self {
        case .resumeLastNormalTab: return "Resume Last Normal Tab"
        case .openEssentials: return "Open Essentials"
        }
    }
}

public struct BrowserSettings: Codable, Equatable, Sendable {
    public var launchBehavior: LaunchBehavior
    public var searchEngine: SearchEngine

    public init(launchBehavior: LaunchBehavior = .resumeLastNormalTab,
                searchEngine: SearchEngine = .duckDuckGo) {
        self.launchBehavior = launchBehavior
        self.searchEngine = searchEngine
    }

    // Missing or unknown values fall back to defaults so an older or newer
    // settings file never resets everything.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BrowserSettings()
        launchBehavior = (try? container.decode(LaunchBehavior.self, forKey: .launchBehavior)) ?? defaults.launchBehavior
        searchEngine = (try? container.decode(SearchEngine.self, forKey: .searchEngine)) ?? defaults.searchEngine
    }
}

/// The restorable part of a normal tab: its URL and title, never live page state.
public struct SavedTab: Codable, Equatable, Sendable {
    public var id: UUID
    public var url: URL?
    public var title: String

    public init(id: UUID, url: URL?, title: String) {
        self.id = id
        self.url = url
        self.title = title
    }
}

/// What is written to disk so normal tabs survive a relaunch.
/// Private tabs are never part of it.
public struct SessionSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var tabs: [SavedTab]
    public var selectedTabID: UUID?

    public init(version: Int = SessionSnapshot.currentVersion, tabs: [SavedTab], selectedTabID: UUID?) {
        self.version = version
        self.tabs = tabs
        self.selectedTabID = selectedTabID
    }

    /// Captures the normal tabs of `store`. The selected tab is the current
    /// one if it is normal, otherwise the last normal tab that was selected.
    public init(capturing store: TabStore) {
        let normal = store.tabs(in: .normal)
        tabs = normal.map { tab in
            // Only web pages are restorable; anything else reopens as Essentials.
            let url = AddressResolver.isStorableWebURL(tab.url) ? tab.url : nil
            return SavedTab(id: tab.id, url: url, title: url == nil ? "" : tab.title)
        }
        let candidate = store.selected?.mode == .normal ? store.selectedID : store.lastNormalSelectedID
        selectedTabID = normal.contains(where: { $0.id == candidate }) ? candidate : nil
        version = Self.currentVersion
    }
}

/// Builds the tab state Poyolu starts with.
public enum LaunchPlanner {
    public static func restore(_ snapshot: SessionSnapshot?, behavior: LaunchBehavior) -> TabStore {
        let records = (snapshot?.tabs ?? []).map {
            TabRecord(id: $0.id, url: AddressResolver.isStorableWebURL($0.url) ? $0.url : nil,
                      title: $0.title, mode: .normal)
        }
        var store = TabStore(tabs: records)

        switch behavior {
        case .resumeLastNormalTab:
            if let id = snapshot?.selectedTabID, store.tab(id) != nil {
                store.select(id)
            } else if let last = store.tabs.last {
                store.select(last.id)
            } else {
                store.open(mode: .normal)
            }
        case .openEssentials:
            // Reuse an existing Essentials tab instead of piling up empty ones.
            if let blank = store.tabs.last(where: { $0.url == nil }) {
                store.select(blank.id)
            } else {
                store.open(mode: .normal)
            }
        }
        return store
    }
}
