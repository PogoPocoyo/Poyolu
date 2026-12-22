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
    public var customSearchTemplate: String?
    public var externalApps: ExternalAppSetting
    /// Master switch for ad, tracker and cookie-banner blocking.
    public var contentBlocking: Bool
    /// IDs of enabled filter lists (see `FilterListCatalog`).
    public var enabledFilterLists: [String]
    public var protectionMode: ProtectionMode
    public var pageFiltering: Bool
    public var automaticFilterUpdates: Bool
    public var shields = ShieldSettings()
    public internal(set) var migratedShields = true
    /// Require Face ID / passcode to see Private tabs after leaving the app.
    public var lockPrivateTabs: Bool
    public var sharePrivateWebsiteData = false
    /// Hide the toolbar while scrolling down on iPhone.
    public var hideToolbarOnScroll: Bool

    public init(launchBehavior: LaunchBehavior = .resumeLastNormalTab,
                searchEngine: SearchEngine = .duckDuckGo,
                customSearchTemplate: String? = nil,
                externalApps: ExternalAppSetting = .alwaysAsk,
                contentBlocking: Bool = true,
                enabledFilterLists: [String] = FilterListCatalog.defaultEnabledIDs,
                lockPrivateTabs: Bool = false,
                hideToolbarOnScroll: Bool = true) {
        self.launchBehavior = launchBehavior
        self.customSearchTemplate = customSearchTemplate.flatMap { CustomSearchTemplate($0)?.value }
        self.searchEngine = searchEngine == .custom && self.customSearchTemplate == nil ? .duckDuckGo : searchEngine
        self.externalApps = externalApps
        self.contentBlocking = contentBlocking
        self.enabledFilterLists = enabledFilterLists
        protectionMode = enabledFilterLists == FilterListCatalog.defaultEnabledIDs ? .advanced : .custom
        pageFiltering = true
        automaticFilterUpdates = true
        self.lockPrivateTabs = lockPrivateTabs
        self.hideToolbarOnScroll = hideToolbarOnScroll
    }

    // Missing or unknown values fall back to defaults so an older or newer
    // settings file never resets everything.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let d = BrowserSettings()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decode(T.self, forKey: key)) ?? fallback
        }
        launchBehavior = value(.launchBehavior, d.launchBehavior)
        customSearchTemplate = (try? container.decode(String.self, forKey: .customSearchTemplate))
            .flatMap { CustomSearchTemplate($0)?.value }
        let engine = value(.searchEngine, d.searchEngine)
        searchEngine = engine == .custom && customSearchTemplate == nil ? .duckDuckGo : engine
        externalApps = value(.externalApps, d.externalApps)
        contentBlocking = value(.contentBlocking, d.contentBlocking)
        enabledFilterLists = value(.enabledFilterLists, d.enabledFilterLists)
        if !container.contains(.protectionMode), Set(enabledFilterLists) == Set(FilterListCatalog.legacyIDs) {
            enabledFilterLists = d.enabledFilterLists
        }
        protectionMode = value(.protectionMode, enabledFilterLists == d.enabledFilterLists ? .advanced : .custom)
        pageFiltering = value(.pageFiltering, protectionMode != .standard)
        automaticFilterUpdates = value(.automaticFilterUpdates, true)
        migratedShields = value(.migratedShields, false)
        shields = value(.shields, ShieldSettings())
        lockPrivateTabs = value(.lockPrivateTabs, d.lockPrivateTabs)
        sharePrivateWebsiteData = value(.sharePrivateWebsiteData, false)
        hideToolbarOnScroll = value(.hideToolbarOnScroll, d.hideToolbarOnScroll)
        if !migratedShields { migrateFilterPresets() }
    }
}

/// The restorable part of a normal tab: its URL and title, never live page state.
public struct SavedTab: Codable, Equatable, Sendable {
    public var id: UUID
    public var url: URL?
    public var title: String

    public var profileID: UUID?

    public init(id: UUID, url: URL?, title: String, profileID: UUID? = nil) {
        self.profileID = profileID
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
            return SavedTab(id: tab.id, url: url, title: url == nil ? "" : tab.title, profileID: tab.profileID)
        }
        let candidate = store.selected?.mode == .normal ? store.selectedID : store.lastNormalSelectedID
        selectedTabID = normal.contains(where: { $0.id == candidate }) ? candidate : nil
        version = Self.currentVersion
    }
}

/// Builds the tab state Poyolu starts with.
public enum LaunchPlanner {
    public static func restore(_ snapshot: SessionSnapshot?, behavior: LaunchBehavior, newTabProfileID: UUID? = nil) -> TabStore {
        let records = (snapshot?.tabs ?? []).map {
            TabRecord(id: $0.id, url: AddressResolver.isStorableWebURL($0.url) ? $0.url : nil,
                      title: $0.title, mode: .normal, profileID: $0.profileID)
        }
        var store = TabStore(tabs: records)

        switch behavior {
        case .resumeLastNormalTab:
            if let id = snapshot?.selectedTabID, store.tab(id) != nil {
                store.select(id)
            } else if let last = store.tabs.last {
                store.select(last.id)
            } else {
                store.open(mode: .normal, profileID: newTabProfileID)
            }
        case .openEssentials:
            // Reuse an existing Essentials tab instead of piling up empty ones.
            if let blank = store.tabs.last(where: { $0.url == nil && $0.profileID == newTabProfileID }) {
                store.select(blank.id)
            } else {
                store.open(mode: .normal, profileID: newTabProfileID)
            }
        }
        return store
    }
}
