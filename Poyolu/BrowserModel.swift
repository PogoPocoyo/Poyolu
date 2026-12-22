import Foundation
import LocalAuthentication
import Observation
import PoyoluCore
import UIKit
import WebKit

/// The app's state: tabs, Essentials, settings, history and the live web
/// views. Pure rules live in PoyoluCore; this class wires them to WebKit,
/// the file system and the UI.
@MainActor
@Observable
final class BrowserModel {
    private(set) var tabs: TabStore {
        didSet {
            if tabs.selectedID != oldValue.selectedID { readerRequest = nil }
        }
    }
    private(set) var essentials: Essentials
    private(set) var settings: BrowserSettings
    private(set) var history: History
    private(set) var sitePreferences: SitePreferenceStore
    private var privateDesktopLayouts: [String: DesktopLayout] = [:]
    private var privateProtection: [String: SitePreferences] = [:]
    private var privateHiddenItems: [String: [String]] = [:]
    private(set) var privateSignIns: PrivateSignInExceptions
    private(set) var profiles: SignInProfiles
    @ObservationIgnored private var cleanupTask: Task<Void, Never>?

    let blocker: ContentBlocker
    let downloads: DownloadManager
    /// Arc-style spaces for normal tabs.
    let spaces: SpaceStore
    let bookmarks: BookmarkStore
    /// How the floating island is laid out.
    var toolbar: ToolbarConfig = ToolbarConfig.load() {
        didSet { if toolbar != oldValue { toolbar.save() } }
    }

    /// Bar settings for single sites (colour, shrinking), by site name.
    var siteBars: [String: SiteBar] = SiteBar.load() {
        didSet { if siteBars != oldValue { SiteBar.save(siteBars) } }
    }

    /// The selected page's site name, used as its key for per-site settings.
    var selectedSiteKey: String? {
        guard let url = selectedWebTab?.url ?? selectedTab?.url, url.host != nil else { return nil }
        return AddressResolver.displayHost(for: url)
    }

    var selectedSiteBar: SiteBar { selectedSiteKey.flatMap { siteBars[$0] } ?? SiteBar() }

    func updateSelectedSiteBar(_ change: (inout SiteBar) -> Void) {
        guard let key = selectedSiteKey else { return }
        var bar = siteBars[key] ?? SiteBar()
        change(&bar)
        siteBars[key] = bar.isEmpty ? nil : bar
    }

    /// The Quick Peek sheet's web view, if one is open.
    var peek: WebTab?
    var isShowingTabSwitcher = false {
        didSet { if !isShowingTabSwitcher { overviewSection = nil } }
    }
    /// Which Space (or Private) the tab overview opens on; nil = the current one.
    var overviewSection: TabSection?
    /// True while the address field is being edited (the bar's other
    /// buttons step aside).
    var isEditingAddress = false
    /// The full-screen search shown when the address pill is tapped.
    var isShowingSearch = false {
        didSet { isEditingAddress = isShowingSearch }
    }
    var isShowingPageMenu = false
    var browserTool: BrowserTool?
    var startWithCommands = false

    private var sessionFile: String {
        "sessions-" + (profiles.preferredID?.uuidString ?? "default") + ".json"
    }

    func savedSessions() throws -> [NamedSession] {
        let url = stateStore.fileURL(sessionFile)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([NamedSession].self, from: Data(contentsOf: url))
    }

    func saveSessions(_ sessions: [NamedSession]) throws {
        guard selectedMode == .normal, sessions.allSatisfy({ $0.profile == profiles.preferredID })
        else { throw CocoaError(.fileWriteNoPermission) }
        try stateStore.save(sessions, to: sessionFile)
    }

    func restoreSession(_ session: NamedSession) {
        guard selectedMode == .normal, session.profile == profiles.preferredID else { return }
        let mapping = session.append(to: &tabs, profile: profiles.preferredID)
        spaces.assignRestoredTabs(mapping, store: tabs)
        materializeSelectedTab()
        scheduleSave()
    }
    /// Opens Settings straight on the navigation bar's settings.
    var isShowingToolbarCustomizer: Bool {
        get { false }
        set {
            guard newValue else { return }
            settingsStart = .toolbar
            isShowingSettings = true
        }
    }
    var isShowingSettings = false
    /// The share sheet for the current page.
    var isShowingShare = false
    /// The Settings screen to open on (the root, or straight to the
    /// navigation bar's settings).
    var settingsStart: SettingsPane = .root

    /// The Library: history, bookmarks (Essentials) and downloads, as one
    /// full page.
    var isShowingLibrary = false
    var librarySection: LibrarySection = .history
    var isShowingHistory: Bool {
        get { isShowingLibrary && librarySection == .history }
        set { setLibrary(.history, shown: newValue) }
    }
    var isShowingDownloads: Bool {
        get { isShowingLibrary && librarySection == .downloads }
        set { setLibrary(.downloads, shown: newValue) }
    }

    func showLibrary(_ section: LibrarySection) {
        librarySection = section
        isShowingPageMenu = false
        isShowingLibrary = true
    }

    private func setLibrary(_ section: LibrarySection, shown: Bool) {
        if shown {
            showLibrary(section)
        } else if librarySection == section {
            isShowingLibrary = false
        }
    }
    /// A page whose passkey sign-in failed because this build can't use passkeys.
    var passkeyFallbackURL: URL?
    var readerArticle: ReaderArticle?
    @ObservationIgnored private var readerRequest: UUID?
    /// A non-web link a page asked to open, waiting for the user's answer.
    var pendingExternalURL: URL?
    var pendingPrivateDownload: PendingPrivateDownload?
    /// A short message shown at the bottom of the screen.
    var toast: String?
    /// Private tabs are hidden until Face ID / passcode succeeds.
    private(set) var isPrivateLocked = false
    private(set) var privateUnlockError: String?
    @ObservationIgnored private var privateUnlockInProgress = false
    @ObservationIgnored private var privateLockEpoch: UInt64 = 0
    /// Incremented to ask the address bar to take focus (e.g. for a new tab).
    private(set) var addressFocusRequest = 0
    /// Incremented when a tab's web view is replaced, so views refresh.
    private(set) var webViewRevision = 0

    @ObservationIgnored private var privateSession = PrivateSession<WKWebsiteDataStore>()
    @ObservationIgnored private var webTabs: [UUID: WebTab] = [:]
    @ObservationIgnored private var peekSourceID: UUID?
    @ObservationIgnored private var activePeek: WebTab?
    /// The page in the link menu's preview, while the menu is open.
    @ObservationIgnored private var linkPreview: WebTab?
    @ObservationIgnored private var adoptPeekOnDismiss = false
    @ObservationIgnored private let stateStore: StateStore
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var historySaveTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    /// Operations queued while the saved history is loading.
    @ObservationIgnored private var historyLoaded = false
    @ObservationIgnored private var pendingHistoryMutations: [History.Mutation] = []
    /// Resources seen while the tracker matcher was still being built.
    @ObservationIgnored private var pendingResourceCounts: [(WeakWebTab, [(URL, FilterResourceType)], URL)] = []
    @ObservationIgnored private var matcherScheduled: Task<Void, Never>?
    @ObservationIgnored private let launchTime = CACurrentMediaTime()

    struct PendingPrivateDownload: Identifiable {
        let id = UUID()
        let filename: String
        let decide: (Bool) -> Void
    }

    init(stateStore: StateStore = BrowserModel.defaultStateStore()) {
        self.stateStore = stateStore
        spaces = SpaceStore()
        var settings = stateStore.loadSettings()
        if !settings.migratedShields {
            let defaults = UserDefaults.standard
            settings.migrateShields(cleanLinks: defaults.object(forKey: "poyolu.cleanLinks") as? Bool,
                                    banners: defaults.object(forKey: "poyolu.cookieBanners") as? Bool,
                                    httpsOnly: defaults.object(forKey: "poyolu.httpsOnly") as? Bool,
                                    manual: defaults.bool(forKey: "privacy.custom"))
            try? stateStore.saveSettings(settings)
        }
        self.settings = settings
        essentials = stateStore.loadEssentials()
        // History can be 10,000 entries; it's decoded off the main thread below.
        history = History()
        sitePreferences = stateStore.load(SitePreferenceStore.self, from: "site-preferences.json") ?? SitePreferenceStore()
        privateSignIns = stateStore.load(PrivateSignInExceptions.self, from: "private-signins.json") ?? PrivateSignInExceptions()
        let profiles = stateStore.load(SignInProfiles.self, from: "sign-in-profiles.json") ?? SignInProfiles()
        self.profiles = profiles
        tabs = LaunchPlanner.restore(stateStore.loadSession(), behavior: settings.launchBehavior,
                                     newTabProfileID: profiles.preferredID)
        bookmarks = BookmarkStore(store: stateStore)
        blocker = ContentBlocker(folder: stateStore.directory.appendingPathComponent("FilterLists", isDirectory: true))
        downloads = DownloadManager(stateStore: stateStore)

        blocker.plan = ShieldRules(settings)
        blocker.collectEstimates = settings.shields.estimates && settings.contentBlocking
        blocker.onRuleListsChanged = { [weak self] _ in
            guard let self else { return }
            for webTab in self.webTabs.values { webTab.refreshContentRules() }
            self.activePeek?.refreshContentRules()
        }
        // Decode the open tabs' saved pictures in the background, so the tab
        // grid doesn't decode them on the main thread as it first draws.
        PageShots.shared.prefetch(tabs.tabs(in: .normal).filter { $0.profileID == nil }.compactMap(\.url))
        spaces.reconcile(tabs, profiles: profiles)
        if settings.launchBehavior == .openEssentials {
            // Open on the start page of the Space last in use, not on any
            // start page (that would quietly switch Spaces at launch).
            let current = spaces.currentID
            if let blank = tabs.tabs(in: .normal).last(where: { $0.url == nil && $0.profileID == profiles.preferredID && spaces.assignment[$0.id] == current }) {
                tabs.select(blank.id)
            } else if let selected = tabs.selected, spaces.assignment[selected.id] != nil,
                      spaces.assignment[selected.id] != current {
                tabs.open(mode: .normal, profileID: profiles.preferredID)
            }
        }
        // The restored page's web view is NOT made here: see windowDidAppear.
        syncSpaces()
        bookmarks.adopt(essentials.pins, spaceID: spaces.currentID)
        PerformanceLog.shared.mark(.modelReady)
        Task { await self.startBlocking() }
        Task { await self.loadHistory() }
        blocker.onMatcherReady = { [weak self] in self?.countPendingResources() }
    }

    /// Decodes the saved history in the background, then merges in any
    /// visits made meanwhile.
    private func loadHistory() async {
        let store = stateStore
        var loaded: History = await withCheckedContinuation { continuation in
            Self.historyQueue.async {
                let saved = store.load([HistoryEntry].self, from: "history.json") ?? []
                continuation.resume(returning: History(entries: saved))
            }
        }
        let queued = pendingHistoryMutations
        pendingHistoryMutations.removeAll()
        for mutation in queued { loaded.apply(mutation) }
        history = loaded
        historyLoaded = true
        if !queued.isEmpty { saveHistoryNow() }
    }

    nonisolated static func defaultStateStore() -> StateStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return StateStore(directory: base.appendingPathComponent("Poyolu", isDirectory: true))
    }

    func updateSettings(_ change: (inout BrowserSettings) -> Void) {
        let before = settings
        change(&settings)
        try? stateStore.saveSettings(settings)
        if before.sharePrivateWebsiteData != settings.sharePrivateWebsiteData {
            // WebKit fixes the store at initialization. Keep records and IDs,
            // materializing background pages only when the user selects them.
            for tab in tabs.tabs(in: .private) {
                webTabs.removeValue(forKey: tab.id)?.tearDown()
            }
            endPrivateSession()
            webViewRevision += 1
            if selectedMode == .private { materializeSelectedTab() }
        }
        let plan = ShieldRules(settings)
        let rebuild = before.contentBlocking != settings.contentBlocking ||
            before.enabledFilterLists != settings.enabledFilterLists || blocker.plan != plan
        blocker.plan = plan
        blocker.collectEstimates = settings.shields.estimates && settings.contentBlocking
        if !blocker.collectEstimates {
            matcherScheduled?.cancel()
            matcherScheduled = nil
            pendingResourceCounts.removeAll()
        }
        if rebuild {
            Task { await blocker.update(enabled: settings.enabledFilterLists,
                                        blockingOn: settings.contentBlocking, force: false) }
        }
        if before.shields.estimates != settings.shields.estimates ||
           before.shields.dismissBanners != settings.shields.dismissBanners ||
           before.contentBlocking != settings.contentBlocking || before.pageFiltering != settings.pageFiltering {
            if before.contentBlocking != settings.contentBlocking { refreshContentRulesEverywhere() }
            for tab in webTabs.values { tab.refreshShieldSettings() }
            activePeek?.refreshShieldSettings()
        }
    }

    func customizeShields(_ change: (inout ShieldSettings) -> Void) {
        updateSettings {
            $0.selectProtection(.custom)
            change(&$0.shields)
        }
    }

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: - Selected tab

    var selectedTab: TabRecord? { tabs.selected }

    var selectedMode: BrowsingMode { tabs.selected?.mode ?? .normal }

    /// The live web view of the selected tab, or nil when it shows Essentials.
    var selectedWebTab: WebTab? {
        _ = webViewRevision
        guard let id = tabs.selectedID else { return nil }
        return webTabs[id]
    }

    func webTab(for id: UUID) -> WebTab? {
        _ = webViewRevision
        return webTabs[id]
    }

    /// Trackers blocked so far across the open tabs' current pages.
    var trackersBlockedInOpenTabs: Int {
        _ = webViewRevision
        return webTabs.values.filter { $0.mode == selectedMode }.reduce(0) { $0 + $1.blockedCount }
    }

    /// Content rule lists for a page: none where the user turned blocking
    /// off for the site, so that needs no recompiling.
    func protection(for url: URL?, mode: BrowsingMode) -> SitePreferences {
        if mode == .private, let site = SiteKey.site(for: url), let prefs = privateProtection[site] { return prefs }
        return sitePreferences.preferences(for: url)
    }

    var selectedProtection: SitePreferences { protection(for: selectedTab?.url, mode: selectedMode) }

    func shields(for url: URL?, mode: BrowsingMode) -> ShieldPolicy {
        ShieldPolicy(settings, site: protection(for: url, mode: mode))
    }

    func countsResources(for url: URL?, mode: BrowsingMode) -> Bool {
        url?.host != nil && shields(for: url, mode: mode).estimates
    }

    func blocksPopup(_ destination: URL, from page: URL, mode: BrowsingMode) -> Bool {
        shields(for: page, mode: mode).popups && blocker.blocksPopup(destination, from: page)
    }

    func contentRuleLists(for url: URL?, mode: BrowsingMode) -> [WKContentRuleList] {
        guard url?.host != nil, shields(for: url, mode: mode).enabled else { return [] }
        return blocker.ruleLists
    }

    /// A recent page picture, for screens that have no page of their own.
    func anyPageSnapshot() -> UIImage? {
        if let snapshot = selectedWebTab?.snapshot { return snapshot }
        return webTabs.values.lazy.compactMap(\.snapshot).first
    }

    /// Set once the app's window is on screen. A WKWebView made before the
    /// window exists (here, in init, for the tab restored at launch) aborts
    /// on the first touch in -[UIGestureRecognizer _delayTouchesForEvent:
    /// inPhase:] (insertObject nil) on iOS 26 and later: the crash on the
    /// first tap or pinch after reopening the app (builds 18 to 35). Web
    /// views are only made once this is true.
    @ObservationIgnored private var windowReady = false

    /// Called by the first window as it appears: makes the restored page.
    func windowDidAppear() {
        guard !windowReady else { return }
        windowReady = true
        materializeSelectedTab()
        loadArchiveIfNeeded()
        archiveStaleTabs()
        scheduleSiteCleanup()
    }

    // MARK: - Tab archive

    // MARK: - Website settings (Settings › Websites)

    func shareable(_ url: URL) -> URL {
        shields(for: url, mode: selectedMode).cleanLinks ? LinkCleaner.clean(url) : url
    }

    /// How dark Dark Page makes sites (Settings > Websites).
    var darkShade: DarkShade = DarkShade.current {
        didSet {
            UserDefaults.standard.set(darkShade.rawValue, forKey: DarkShade.key)
            for webTab in webTabs.values { webTab.applySitePreferences(reloadForDesktopChange: false) }
        }
    }

    /// Darken every site that has no dark look of its own.
    var darkPagesEverywhere: Bool = UserDefaults.standard.bool(forKey: "poyolu.darkPages") {
        didSet {
            UserDefaults.standard.set(darkPagesEverywhere, forKey: "poyolu.darkPages")
            for webTab in webTabs.values { webTab.applySitePreferences(reloadForDesktopChange: false) }
        }
    }

    /// Always try the secure (https) version of a site first.
    var httpsOnly: Bool { settings.shields.httpsOnly }

    /// A playing video goes into Picture in Picture when leaving the app.
    var autoPictureInPicture: Bool = UserDefaults.standard.object(forKey: "poyolu.autoPiP") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoPictureInPicture, forKey: "poyolu.autoPiP") }
    }
    @ObservationIgnored private var autoPiPTab: WebTab?
    @ObservationIgnored private var leftApp = false

    /// The ··· menu's Picture in Picture: the page's video in or out.
    func togglePictureInPicture() {
        guard let webTab = selectedWebTab else { return }
        Task {
            if await webTab.pictureInPicture("toggle") == "none" { showToast("No video to play in Picture in Picture") }
        }
    }

    /// The app is about to leave the screen (home swipe, app switcher, or
    /// Control Center): a playing video goes into Picture in Picture, as
    /// Safari does. Private tabs only by hand.
    func appWillResignActive() {
        leftApp = false
        guard autoPictureInPicture, let webTab = selectedWebTab, selectedMode == .normal,
              !isShowingTabSwitcher else { return }
        Task {
            if await webTab.pictureInPicture("enter") == "pip" { autoPiPTab = webTab }
        }
    }

    /// Back without having left (Control Center, a notification): undo
    /// the automatic Picture in Picture. After really leaving, the video
    /// stays in its window until it's tapped back.
    func appDidBecomeActive() {
        defer { autoPiPTab = nil; leftApp = false }
        guard let webTab = autoPiPTab, !leftApp else { return }
        Task { await webTab.pictureInPicture("exit") }
    }

    /// HTTPS-only couldn't reach a site securely: asks before the insecure page.
    struct InsecurePrompt: Identifiable {
        let id = UUID()
        let url: URL
        weak var tab: WebTab?
    }

    var insecurePrompt: InsecurePrompt?

    func continueInsecure(_ prompt: InsecurePrompt) {
        if let host = prompt.url.host?.lowercased() { HTTPSOnly.allowedInsecureHosts.insert(host) }
        prompt.tab?.load(prompt.url)
        insecurePrompt = nil
    }

    /// Settings › Tabs: after how long an untouched tab moves to its
    /// Space's archive.
    enum ArchiveAfter: String, CaseIterable, Identifiable {
        case never, day, week, month
        var id: String { rawValue }
        var title: String {
            switch self {
            case .never: "Never"
            case .day: "After One Day"
            case .week: "After One Week"
            case .month: "After One Month"
            }
        }
        var interval: TimeInterval? {
            switch self {
            case .never: nil
            case .day: 86_400
            case .week: 7 * 86_400
            case .month: 30 * 86_400
            }
        }
        static let key = "poyolu.archiveAfter"
    }

    /// A tab moved out of the grid after going untouched, kept per Space.
    struct ArchivedTab: Codable, Identifiable, Equatable {
        var id = UUID()
        var url: URL
        var title: String
        var spaceID: UUID
        var archivedAt: Date
        var profileID: UUID? = nil
    }

    var archiveAfter: ArchiveAfter = ArchiveAfter(rawValue: UserDefaults.standard.string(forKey: ArchiveAfter.key) ?? "")
        ?? .never {
        didSet {
            UserDefaults.standard.set(archiveAfter.rawValue, forKey: ArchiveAfter.key)
            archiveStaleTabs()
        }
    }

    /// Archived tabs, newest first.
    private(set) var archivedTabs: [ArchivedTab] = []
    @ObservationIgnored private var archiveLoaded = false
    /// When each normal tab was last looked at.
    @ObservationIgnored private var tabLastUsed: [UUID: Date] = {
        let raw = UserDefaults.standard.dictionary(forKey: "poyolu.tabLastUsed.v1") as? [String: Double] ?? [:]
        var map: [UUID: Date] = [:]
        for (key, value) in raw { if let id = UUID(uuidString: key) { map[id] = Date(timeIntervalSince1970: value) } }
        return map
    }()

    private func markUsed(_ id: UUID) {
        let now = Date()
        // Only a write a minute at most per tab.
        if let last = tabLastUsed[id], now.timeIntervalSince(last) < 60 { return }
        tabLastUsed[id] = now
        saveTabLastUsed()
    }

    private func saveTabLastUsed() {
        let live = Set(tabs.tabs.map(\.id))
        tabLastUsed = tabLastUsed.filter { live.contains($0.key) }
        var raw: [String: Double] = [:]
        for (id, date) in tabLastUsed { raw[id.uuidString] = date.timeIntervalSince1970 }
        UserDefaults.standard.set(raw, forKey: "poyolu.tabLastUsed.v1")
    }

    private func loadArchiveIfNeeded() {
        guard !archiveLoaded else { return }
        archiveLoaded = true
        archivedTabs = stateStore.load([ArchivedTab].self, from: "archived-tabs.json") ?? []
        var changed = false
        for index in archivedTabs.indices {
            let item = archivedTabs[index]
            if let id = spaces.restoredSpace(item.spaceID, profileID: item.profileID), id != item.spaceID {
                archivedTabs[index].spaceID = id
                changed = true
            }
        }
        if changed { saveArchive() }
    }

    private func saveArchive() {
        try? stateStore.save(archivedTabs, to: "archived-tabs.json")
    }

    /// The archive of one Space.
    func archived(in spaceID: UUID) -> [ArchivedTab] {
        archivedTabs.filter { $0.profileID == profiles.preferredID && $0.spaceID == spaceID }
    }

    /// Moves normal tabs nobody has looked at for the chosen time into
    /// their Space's archive. Never the current tab or a pinned one, and
    /// never Private tabs. A tab with no record yet starts counting now.
    func archiveStaleTabs() {
        guard windowReady, let interval = archiveAfter.interval else { return }
        let now = Date()
        let pinned = Set(pinnedTabIDs)
        var moved: [ArchivedTab] = []
        var stamped = false
        for tab in tabs.tabs(in: .normal) where tab.id != tabs.selectedID && !pinned.contains(tab.id) {
            guard let last = tabLastUsed[tab.id] else {
                tabLastUsed[tab.id] = now
                stamped = true
                continue
            }
            guard now.timeIntervalSince(last) > interval else { continue }
            if let url = tab.url {
                moved.append(ArchivedTab(url: url, title: tab.title, spaceID: spaces.spaceID(for: tab.id), archivedAt: now, profileID: tab.profileID))
            }
            webTabs.removeValue(forKey: tab.id)?.tearDown()
            tabs.close(tab.id)
        }
        if stamped || !moved.isEmpty { saveTabLastUsed() }
        guard !moved.isEmpty else { return }
        archivedTabs.insert(contentsOf: moved, at: 0)
        if archivedTabs.count > 300 { archivedTabs.removeLast(archivedTabs.count - 300) }
        saveArchive()
        scheduleSiteCleanup()
        syncSpaces()
        webViewRevision += 1
        scheduleSave()
        showToast(moved.count == 1 ? "1 tab archived" : "\(moved.count) tabs archived")
    }

    /// Opens an archived tab again, in its own Space.
    func restoreArchived(_ archived: ArchivedTab) {
        guard archived.profileID == profiles.preferredID else { return }
        archivedTabs.removeAll { $0.id == archived.id }
        saveArchive()
        if spaces.space(archived.spaceID) != nil { spaces.setCurrent(archived.spaceID) }
        openInProfile(archived.profileID)
        load(archived.url)
    }

    func deleteArchived(_ archived: ArchivedTab) {
        guard archived.profileID == profiles.preferredID else { return }
        archivedTabs.removeAll { $0.id == archived.id }
        saveArchive()
    }

    func clearArchive(in spaceID: UUID? = nil) {
        archivedTabs.removeAll { $0.profileID == profiles.preferredID && (spaceID == nil || $0.spaceID == spaceID) }
        saveArchive()
    }

    /// Creates the selected tab's web view if it has a page but no live view
    /// yet, e.g. a tab restored at launch. Its URL loads fresh. A page whose
    /// content process was stopped while it was out of sight reloads now.
    private func materializeSelectedTab() {
        syncSpaces()
        guard let tab = tabs.selected else { return }
        if let existing = webTabs[tab.id] {
            existing.reloadIfContentProcessEnded()
            return
        }
        guard windowReady, let url = tab.url else { return }
        let webTab = makeWebTab(for: tab, storeID: tab.mode == .private ? privateStoreID(for: url) : nil)
        webTab.load(url)
    }

    private func makeWebTab(for tab: TabRecord, storeID: UUID?) -> WebTab {
        let webTab = WebTab(mode: tab.mode, privateStoreID: storeID, profileID: tab.profileID, host: self)
        webTab.tabID = tab.id
        webTabs[tab.id] = webTab
        webViewRevision += 1
        return webTab
    }

    // MARK: - Navigation

    /// Handles text submitted from the address bar.
    func submitAddress(_ text: String) {
        guard let input = AddressResolver.resolve(text, engine: settings.searchEngine, customTemplate: settings.customSearchTemplate) else { return }
        load(input.url)
    }

    /// Loads a URL in the selected tab, opening a normal tab if none exists.
    func load(_ url: URL) {
        if tabs.selected == nil { tabs.open(mode: .normal, profileID: profiles.preferredID) }
        guard let tab = tabs.selected else { return }
        let storeID = tab.mode == .private ? privateStoreID(for: url) : nil
        let webTab: WebTab
        if let existing = webTabs[tab.id], existing.privateStoreID == storeID {
            webTab = existing
        } else {
            webTabs.removeValue(forKey: tab.id)?.tearDown()
            webTab = makeWebTab(for: tab, storeID: storeID)
        }
        tabs.update(tab.id, url: url, title: "")
        webTab.load(url)
        if tab.mode == .normal { scheduleSave() }
    }

    func goBack() { selectedWebTab?.goBack() }
    func goForward() { selectedWebTab?.goForward() }
    func reloadOrStop() { selectedWebTab?.reloadOrStop() }

    func focusAddressBar() {
        addressFocusRequest += 1
        isShowingSearch = true
    }

    /// Opens a URL handed to Poyolu from outside (share extension, links).
    func openExternally(_ url: URL) {
        if url.scheme?.lowercased() == "poyolu" {
            let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value
            if let target, let resolved = AddressResolver.resolve(target, engine: settings.searchEngine, customTemplate: settings.customSearchTemplate) {
                openInNewTab(resolved.url, mode: .normal)
            }
            return
        }
        if AddressResolver.isStorableWebURL(url) { openInNewTab(url, mode: .normal) }
    }

    func openPendingSharedURLs() {
        for url in SharedInbox.takeAll() { openInNewTab(url, mode: .normal) }
    }

    private func openInNewTab(_ url: URL, mode: BrowsingMode, after sourceID: UUID? = nil) {
        // A child belongs to its origin, even when the default for new tabs changed.
        if let sourceID {
            guard tabs.openLink(url, from: sourceID) != nil else { return }
        } else {
            tabs.open(url: url, mode: mode, profileID: profiles.preferredID)
        }
        isShowingTabSwitcher = false
        materializeSelectedTab()
        scheduleSave()
    }

    // MARK: - Tabs

    /// Opens a new tab on the start page; `focus` also opens search at once.
    func newTab(mode: BrowsingMode, focus: Bool = true) {
        tabs.open(mode: mode, profileID: profiles.preferredID)
        syncSpaces()
        isShowingTabSwitcher = false
        if focus { focusAddressBar() }
        scheduleSave()
    }

    /// Opens a new normal tab in a given space.
    func newTab(inSpace spaceID: UUID) {
        guard spaces.space(spaceID) != nil else { return }
        spaces.setCurrent(spaceID)
        newTab(mode: .normal)
    }

    private func accessibleTab(_ id: UUID) -> Bool {
        guard let tab = tabs.tab(id) else { return false }
        return tab.isPrivate || tab.profileID == profiles.preferredID
    }

    func select(_ id: UUID) {
        guard accessibleTab(id) else { return }
        tabs.select(id)
        materializeSelectedTab()
        isShowingTabSwitcher = false
        scheduleSave()
    }

    func close(_ id: UUID, keepPrivateMode: Bool = true) {
        guard accessibleTab(id) else { return }
        let wasSelected = id == tabs.selectedID
        let closed = tabs.tab(id)
        let space = spaces.spaceID(for: id)
        // Normal tabs with a page can be reopened (hold + in the tab grid).
        if let closed, closed.mode == .normal, let url = closed.url {
            closedHistory.insert(ClosedTab(url: url, title: closed.title, spaceID: space, profileID: closed.profileID), at: 0)
            if recentlyClosed.count > 20, let oldest = recentlyClosed.last { closedHistory.removeAll { $0.id == oldest.id } }
        }
        if pinnedTabIDs.contains(id) { pinnedTabIDs.removeAll { $0 == id } }
        webTabs.removeValue(forKey: id)?.tearDown()
        tabs.close(id)
        if closed?.mode == .normal { scheduleSiteCleanup() }
        if closed?.isPrivate == true && !tabs.hasPrivatePages {
            endPrivateSession()
        }
        if tabs.tabs.isEmpty && closed?.isPrivate != true { tabs.open(mode: .normal, profileID: profiles.preferredID) }
        // Closing the selected tab stays in its space, as in Arc: the next
        // tab of that space takes over, or a fresh one if it was the last.
        if wasSelected, closed?.mode == .normal, let selected = tabs.selected,
           selected.mode != .normal || spaces.spaceID(for: selected.id) != space {
            let rest = activeNormalTabs.filter { spaces.assignment[$0.id] == space }
            if let next = rest.first(where: { $0.id == spaces.lastSelectedTab(in: space) }) ?? rest.last {
                tabs.select(next.id)
            } else {
                spaces.setCurrent(space)
                tabs.open(mode: .normal, profileID: profiles.preferredID)
            }
        }
        if wasSelected && closed?.isPrivate == true && selectedMode == .normal {
            if keepPrivateMode {
                // Start fresh in Incognito after the last tab's web view is torn down.
                tabs.open(mode: .private)
            } else {
                spaces.resolveSelection(&tabs, returningFromPrivate: true)
            }
        }
        materializeSelectedTab()
        webViewRevision += 1
        scheduleSave()
    }

    func showPrivateStartPage() {
        tabs.showPrivateStartPage()
        isShowingTabSwitcher = false
        materializeSelectedTab()
        scheduleSave()
    }

    func closeSelectedTab() {
        if let id = tabs.selectedID { close(id) }
    }

    private func endPrivateSession() {
        downloads.endPrivateSession()
        if activePeek?.mode == .private {
            closePeek()
            activePeek?.tearDown()
            activePeek = nil
            peekSourceID = nil
        }
        if linkPreview?.mode == .private {
            linkPreview?.tearDown()
            linkPreview = nil
        }
        privateDesktopLayouts.removeAll()
        privateHiddenItems.removeAll()
        privateProtection.removeAll()
        if let retired = privateSession.retire() {
            retired.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        }
    }

    func closeAllPrivateTabs() {
        for tab in tabs.tabs(in: .private) { webTabs.removeValue(forKey: tab.id)?.tearDown() }
        let wasPrivate = selectedMode == .private
        tabs.closeAll(in: .private)
        endPrivateSession()
        if wasPrivate { tabs.open(mode: .private) }
        materializeSelectedTab()
        webViewRevision += 1
        scheduleSave()
    }

    /// The tabs of the current section: Private tabs, or the normal tabs of
    /// the current space.
    var sectionTabs: [TabRecord] {
        selectedMode == .private ? tabs.tabs(in: .private) : tabsInSpace(spaces.currentID)
    }

    var activeNormalTabs: [TabRecord] { spaces.visibleTabs(in: tabs) }

    func tabsInSpace(_ spaceID: UUID) -> [TabRecord] {
        guard spaces.space(spaceID) != nil else { return [] }
        return activeNormalTabs.filter { spaces.spaceID(for: $0.id) == spaceID }
    }

    /// Moves to another space, returning to the tab last used there.
    func switchSpace(_ spaceID: UUID) {
        let section = tabsInSpace(spaceID)
        if let last = spaces.lastSelectedTab(in: spaceID), section.contains(where: { $0.id == last }) {
            select(last)
        } else if let first = section.last {
            select(first.id)
        } else {
            newTab(inSpace: spaceID)
        }
    }

    /// Makes a Space the current one from the tab grid's group switch,
    /// staying in the grid: its last-used tab is selected (or a start page
    /// is opened in it if it has none), so leaving the grid, new tabs, the
    /// start page and the next launch are all in that Space.
    func enterSpace(_ spaceID: UUID) {
        guard spaces.space(spaceID) != nil else { return }
        if let selected = tabs.selected, selected.mode == .normal, spaces.spaceID(for: selected.id) == spaceID {
            spaces.setCurrent(spaceID)
            return
        }
        let section = tabsInSpace(spaceID)
        if let target = section.first(where: { $0.id == spaces.lastSelectedTab(in: spaceID) }) ?? section.last {
            tabs.select(target.id)
        } else {
            spaces.setCurrent(spaceID)
            tabs.open(mode: .normal, profileID: profiles.preferredID)
        }
        materializeSelectedTab()
        scheduleSave()
    }

    // MARK: Tab Islands and multi-selection

    private var lastMove: (receipt: ProfileSpaces.MoveReceipt, selected: UUID?, pins: Set<UUID>)?
    var moveCount: Int {
        guard let lastMove, spaces.space(lastMove.receipt.source) != nil,
              spaces.space(lastMove.receipt.target) != nil else { return 0 }
        return lastMove.receipt.ids.count
    }

    func undoMove() -> UUID? {
        guard let move = lastMove else { return nil }
        lastMove = nil
        guard Set(pinnedTabIDs).intersection(move.receipt.ids) == move.pins,
              move.receipt.ids.isSubset(of: Set(activeNormalTabs.map(\.id))),
              spaces.undoTransfer(move.receipt) else {
            showToast("Tabs have changed. Move could not be undone.")
            return nil
        }
        if let id = move.selected, tabs.tab(id) != nil, spaces.assignment[id] == move.receipt.source {
            tabs.select(id)
            materializeSelectedTab()
        } else { enterSpace(move.receipt.source) }
        scheduleSave()
        return move.receipt.source
    }

    func review(in space: UUID, days: Int) -> [UUID: String] {
        TabReview.candidates(tabsInSpace(space), profile: profiles.preferredID, selected: tabs.selectedID,
                             pinned: Set(pinnedTabIDs), used: tabLastUsed,
                             cutoff: Date().addingTimeInterval(-Double(days) * 86400))
    }

    func reviewClose(_ ids: Set<UUID>, in space: UUID, days: Int, archive: Bool) {
        let valid = ids.intersection(review(in: space, days: days).keys)
        guard !valid.isEmpty, selectedMode == .normal, spaces.currentID == space else { return }
        if archive {
            loadArchiveIfNeeded()
            guard archivedTabs.count + valid.count <= 300 else {
                showToast("Archive full. Restore or remove older entries first.")
                return
            }
        }
        closeTabs(valid, in: space)
        guard archive, let batch = pendingTabUndo?.batch, batch.ids == valid else { return }
        let entries = batch.pages.compactMap { page -> ArchivedTab? in
            guard let url = page.url else { return nil }
            return ArchivedTab(url: url, title: page.title, spaceID: space, archivedAt: Date(), profileID: batch.profileID)
        }
        pendingTabUndo?.archiveIDs = Set(entries.map(\.id))
        archivedTabs.insert(contentsOf: entries, at: 0)
        saveArchive()
    }
    var canUndoArchive: Bool { pendingTabUndo?.archiveIDs.isEmpty == false }

    private struct PendingTabUndo {
        let batch: TabCloseBatch
        let historyIDs: Set<UUID>
        let displaced: [ClosedTab]
        var archiveIDs = Set<UUID>()
    }
    private var pendingTabUndo: PendingTabUndo?

    func undoCount(in space: UUID) -> Int {
        guard let pending = pendingTabUndo, pending.batch.profileID == profiles.preferredID,
              pending.batch.spaceID == space, selectedMode == .normal else { return 0 }
        return pending.batch.pages.count
    }

    func selectableTabs(in space: UUID) -> Set<UUID> {
        let pinned = Set(pinnedTabIDs)
        return Set(tabsInSpace(space).compactMap { tab in
            guard !pinned.contains(tab.id), AddressResolver.isStorableWebURL(tab.url) else { return nil }
            return tab.id
        })
    }

    func groupTabs(_ ids: Set<UUID>, in space: UUID, name: String, addingTo target: UUID? = nil) {
        spaces.group(ids.intersection(selectableTabs(in: space)), in: space, name: name, addingTo: target)
    }

    @discardableResult
    func moveTabs(_ ids: Set<UUID>, from source: UUID, to target: UUID, following anchor: UUID? = nil) -> Bool {
        guard !ids.isEmpty, spaces.space(target) != nil, target != source else { return false }
        let picked = ids.intersection(Set(tabsInSpace(source).filter { $0.url != nil }.map(\.id)))
        guard picked == ids, anchor.map({ picked.contains($0) }) ?? true,
              let receipt = spaces.transfer(picked, from: source, to: target) else { return false }
        lastMove = (receipt, tabs.selectedID, Set(pinnedTabIDs).intersection(picked))
        if let anchor {
            // A held drop follows its cards. Avoid creating a start page in
            // the source or loading its neighbour on the way to the target.
            tabs.select(anchor)
            materializeSelectedTab()
        } else if let selected = tabs.selectedID, picked.contains(selected) {
            // The overview stays in the source Space after a bulk move.
            enterSpace(source)
        }
        scheduleSave()
        return true
    }

    /// The history list stays capped at 20. A separate, in-memory batch can
    /// restore every tab, even when an island is larger than that list.
    func closeTabs(_ ids: Set<UUID>, in space: UUID) {
        guard spaces.space(space) != nil, spaces.currentID == space,
              let batch = TabCloseBatch(closing: ids, in: tabs, profileID: profiles.preferredID,
                   spaceID: space, assignment: spaces.assignment, pinned: Set(pinnedTabIDs),
                   islands: spaces.islands(in: space)) else { return }
        let entries: [ClosedTab] = batch.pages.reversed().prefix(20).compactMap { page in
            guard let url = page.url else { return nil }
            return ClosedTab(url: url, title: page.title, spaceID: space, profileID: batch.profileID)
        }
        let displaced = Array(recentlyClosed.dropFirst(20 - entries.count))
        let removed = Set(displaced.map(\.id))
        pendingTabUndo = PendingTabUndo(batch: batch, historyIDs: Set(entries.map(\.id)), displaced: displaced)
        closedHistory = entries + closedHistory.filter { !removed.contains($0.id) }

        for page in batch.pages {
            webTabs.removeValue(forKey: page.id)?.tearDown()
            tabLastUsed[page.id] = nil
        }
        tabs.closeBatch(batch, assignment: spaces.assignment)
        materializeSelectedTab()
        webViewRevision += 1
        scheduleSiteCleanup()
        scheduleSave()
    }

    func undoClose(in space: UUID) {
        guard undoCount(in: space) > 0, spaces.space(space) != nil,
              let pending = pendingTabUndo,
              tabs.undoBatch(pending.batch, profileID: profiles.preferredID, assignment: spaces.assignment)
        else { return }
        pendingTabUndo = nil
        if !pending.archiveIDs.isEmpty {
            archivedTabs.removeAll { pending.archiveIDs.contains($0.id) }
            saveArchive()
        }
        let others = closedHistory.filter { !pending.historyIDs.contains($0.id) }
        let room = max(0, 20 - others.filter { $0.profileID == pending.batch.profileID }.count)
        closedHistory = others + Array(pending.displaced.prefix(room))
        spaces.restoreMembership(pending.batch, store: tabs)
        let now = Date()
        for page in pending.batch.pages { tabLastUsed[page.id] = now }
        saveTabLastUsed()
        materializeSelectedTab()
        webViewRevision += 1
        scheduleSave()
    }

    func closePrivateSelection(_ ids: Set<UUID>) {
        guard !isPrivateLocked else { return }
        let pages = tabs.tabs(in: .private).filter { $0.url != nil && ids.contains($0.id) }
        guard !pages.isEmpty else { return }
        for tab in pages { webTabs.removeValue(forKey: tab.id)?.tearDown() }
        tabs.closePrivateSelection(Set(pages.map(\.id)))
        if !tabs.hasPrivatePages {
            endPrivateSession()
            showPrivateStartPage()
        } else {
            materializeSelectedTab()
        }
        webViewRevision += 1
    }

    // MARK: Recently closed, pinned and reordered tabs

    /// A closed normal tab that can be opened again.
    struct ClosedTab: Identifiable, Equatable, Codable {
        var id = UUID()
        var url: URL
        var title: String
        var spaceID: UUID
        var profileID: UUID? = nil
    }

    /// Recently closed normal tabs, newest first. Kept across launches
    /// (normal tabs only; Private ones are never remembered).
    var recentlyClosed: [ClosedTab] { closedHistory.filter { $0.profileID == profiles.preferredID } }
    private var closedHistory: [ClosedTab] = BrowserModel.loadRecentlyClosed() {
        didSet {
            if let data = try? JSONEncoder().encode(closedHistory) {
                UserDefaults.standard.set(data, forKey: "poyolu.recentlyClosed.v1")
            }
        }
    }

    private static func loadRecentlyClosed() -> [ClosedTab] {
        guard let data = UserDefaults.standard.data(forKey: "poyolu.recentlyClosed.v1") else { return [] }
        return (try? JSONDecoder().decode([ClosedTab].self, from: data)) ?? []
    }

    /// Opens a closed tab again, in its own tab group.
    func reopen(_ closed: ClosedTab) {
        guard closed.profileID == profiles.preferredID else { return }
        if pendingTabUndo?.historyIDs.contains(closed.id) == true { pendingTabUndo = nil }
        closedHistory.removeAll { $0.id == closed.id }
        if let id = spaces.restoredSpace(closed.spaceID, profileID: closed.profileID) { spaces.setCurrent(id) }
        openInProfile(closed.profileID)
        load(closed.url)
    }

    /// Tabs pinned above the tab grid, shown in every tab group.
    var pinnedTabIDs: [UUID] = (UserDefaults.standard.stringArray(forKey: "poyolu.pinnedTabs.v1") ?? [])
        .compactMap(UUID.init(uuidString:)) {
        didSet {
            UserDefaults.standard.set(pinnedTabIDs.map(\.uuidString), forKey: "poyolu.pinnedTabs.v1")
        }
    }

    /// The pinned tabs that still exist, in pinned order.
    var pinnedTabs: [TabRecord] { pinnedTabIDs.compactMap { tabs.tab($0) }.filter { !$0.isPrivate && $0.profileID == profiles.preferredID } }

    func togglePinned(_ id: UUID) {
        guard accessibleTab(id) else { return }
        if pinnedTabIDs.contains(id) {
            pinnedTabIDs.removeAll { $0 == id }
        } else if tabs.tab(id)?.mode == .normal {
            spaces.ungroup([id], in: spaces.spaceID(for: id))
            pinnedTabIDs.append(id)
        }
    }

    /// Moves a tab to just before another one (a card dragged in the grid),
    /// into that tab's group.
    func moveTab(_ id: UUID, before targetID: UUID?) {
        guard id != targetID, accessibleTab(id) else { return }
        if let targetID, !accessibleTab(targetID) || tabs.tab(id)?.mode != tabs.tab(targetID)?.mode { return }
        if let targetID, tabs.tab(targetID)?.mode == .normal, tabs.tab(id)?.mode == .normal {
            spaces.move(tabID: id, to: spaces.spaceID(for: targetID))
            if id == tabs.selectedID { spaces.didSelect(tabID: id) }
        }
        tabs.move(id, before: targetID)
        scheduleSave()
    }

    func moveTab(_ tabID: UUID, toSpace spaceID: UUID) {
        guard accessibleTab(tabID), tabs.tab(tabID)?.mode == .normal, spaces.space(spaceID) != nil else { return }
        spaces.move(tabID: tabID, to: spaceID)
        if tabID == tabs.selectedID { spaces.didSelect(tabID: tabID) }
    }

    func removeSpace(_ spaceID: UUID, relocatingTo destination: UUID) {
        guard spaces.space(spaceID) != nil, spaces.space(destination) != nil, destination != spaceID else { return }
        lastMove = nil
        loadArchiveIfNeeded()
        if pendingTabUndo?.batch.spaceID == spaceID { pendingTabUndo = nil }
        spaces.remove(spaceID, relocatingTo: destination)
        bookmarks.spaceRemoved(spaceID, fallback: destination)
        for index in archivedTabs.indices where archivedTabs[index].spaceID == spaceID {
            archivedTabs[index].spaceID = destination
        }
        saveArchive()
        if let selected = tabs.selected, selected.mode == .normal { spaces.didSelect(tabID: selected.id) }
    }

    /// Keeps spaces in step with the tab list: new normal tabs join the
    /// current space, and selecting a tab makes its space current.
    private func syncSpaces() {
        spaces.reconcile(tabs, profiles: profiles)
        if tabs.selected == nil || (selectedMode == .normal && selectedTab?.profileID != profiles.preferredID) {
            spaces.resolveSelection(&tabs)
        }
        if let selected = tabs.selected, selected.mode == .normal {
            spaces.didSelect(tabID: selected.id)
            markUsed(selected.id)
        }
    }

    /// Selects the next (+1) or previous (-1) tab in the current section.
    func cycleTabs(by delta: Int) {
        let section = sectionTabs
        guard section.count > 1, let index = section.firstIndex(where: { $0.id == tabs.selectedID }) else { return }
        select(section[(index + delta + section.count) % section.count].id)
    }

    // MARK: - Quick Peek

    private func startPeek(_ url: URL, from source: WebTab) {
        if source === activePeek {
            // A long-press inside the peek moves the peek along.
            source.load(url)
            return
        }
        activePeek?.tearDown()
        let storeID = source.mode == .private ? privateStoreID(for: url) : nil
        let peekTab = WebTab(mode: source.mode, privateStoreID: storeID, profileID: source.profileID, host: self)
        peekSourceID = source.tabID
        adoptPeekOnDismiss = false
        activePeek = peekTab
        peekTab.load(url)
        peek = peekTab
    }

    /// Dismisses the peek; once the sheet is gone, its page moves into a new
    /// tab next to its source, in the source's mode, without reloading.
    private var backgroundPeek = false
    func openPeekInTab(background: Bool = false) {
        backgroundPeek = background
        adoptPeekOnDismiss = true
        peek = nil
    }

    func closePeek() {
        adoptPeekOnDismiss = false
        peek = nil
    }

    /// Called when the peek sheet has finished dismissing, however it was closed.
    func peekDidDismiss() {
        guard let peekTab = activePeek else { return }
        activePeek = nil
        if peekTab.mode == .normal { scheduleSiteCleanup() }
        defer {
            adoptPeekOnDismiss = false
            backgroundPeek = false
            peekSourceID = nil
        }
        guard adoptPeekOnDismiss, let url = peekTab.url,
              peekTab.mode == .private || peekTab.profileID == profiles.preferredID else {
            peekTab.tearDown()
            return
        }
        let record = tabs.open(url: url, title: peekTab.title, mode: peekTab.mode,
                               after: peekSourceID, select: !backgroundPeek, profileID: peekTab.profileID)
        syncSpaces()
        peekTab.tabID = record.id
        webTabs[record.id] = peekTab
        webViewRevision += 1
        if record.mode == .normal { scheduleSave() }
    }

    // MARK: - Essentials

    var isSelectedPageBookmarked: Bool {
        bookmarks.bookmark(for: selectedTab?.url) != nil
    }

    /// The ··· menu's star: bookmarks the page in the current Space (or
    /// removes its bookmark).
    func toggleBookmarkForSelectedPage() {
        guard let tab = selectedTab, let url = tab.url, AddressResolver.isStorableWebURL(url) else { return }
        if let existing = bookmarks.bookmark(for: url) {
            bookmarks.remove(existing.id)
        } else {
            bookmarks.add(url: url, title: tab.title, spaceID: spaces.spaceID(for: tab.id))
        }
    }

    var canPinSelectedPage: Bool {
        AddressResolver.isStorableWebURL(selectedTab?.url)
    }

    var isSelectedPagePinned: Bool {
        essentials.isPinned(selectedTab?.url)
    }

    func togglePinForSelectedPage() {
        guard let tab = selectedTab, let url = tab.url else { return }
        if let pin = essentials.pin(for: url) {
            essentials.remove(pin.id)
            showToast("Removed from Essentials")
        } else {
            _ = try? essentials.add(url: url, title: tab.title)
            showToast("Pinned to Essentials")
        }
        saveEssentials()
    }

    /// Pins or unpins any page (from the start page's cards).
    func togglePin(url: URL, title: String) {
        guard AddressResolver.isStorableWebURL(url) else { return }
        if let pin = essentials.pin(for: url) {
            essentials.remove(pin.id)
            showToast("Removed from Essentials")
        } else {
            _ = try? essentials.add(url: url, title: title)
            showToast("Pinned to Essentials")
        }
        saveEssentials()
    }

    func open(_ pin: Pin) {
        load(pin.url)
    }

    func renamePin(_ id: UUID, to title: String) {
        essentials.rename(id, to: title)
        saveEssentials()
    }

    func removePin(_ id: UUID) {
        essentials.remove(id)
        saveEssentials()
    }

    func movePins(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        essentials.move(fromOffsets: offsets, toOffset: destination)
        saveEssentials()
    }

    func shiftPin(_ id: UUID, by delta: Int) {
        essentials.shift(id, by: delta)
        saveEssentials()
    }

    private func saveEssentials() {
        try? stateStore.saveEssentials(essentials)
    }

    // MARK: - Page tools

    var selectedSitePreferences: SitePreferences {
        sitePreferences.preferences(for: selectedTab?.url)
    }

    var selectedSite: String? { SiteKey.site(for: selectedTab?.url) }

    /// Whether Dark Page is on for the current site (its own choice, or
    /// Settings' Dark Pages for every site).
    var isDarkPageOnForSelectedSite: Bool {
        selectedSitePreferences.darkMode ?? darkPagesEverywhere
    }

    func toggleDarkMode() {
        let on = isDarkPageOnForSelectedSite
        updateSitePreference { $0.darkMode = !on }
        selectedWebTab?.applySitePreferences(reloadForDesktopChange: false)
    }

    var selectedDesktopLayout: DesktopLayout {
        desktopLayout(for: selectedTab?.url, mode: selectedMode)
    }

    func toggleDesktopSite() {
        setDesktopLayout(selectedDesktopLayout.togglingDesktopRequest)
    }

    func toggleForceDesktopLayout() {
        setDesktopLayout(selectedDesktopLayout.togglingForce)
    }

    private func setDesktopLayout(_ layout: DesktopLayout) {
        guard canPinSelectedPage, let site = selectedSite else { return }
        if selectedMode == .private {
            privateDesktopLayouts[site] = layout
        } else {
            updateSitePreference { $0.desktopLayout = layout }
        }
        selectedWebTab?.applySitePreferences(reloadForDesktopChange: true)
    }

    func zoom(by direction: Int) {
        let current = sitePreferences.zoom(for: selectedTab?.url)
        let next = direction == 0 ? 1.0 : SitePreferenceStore.step(current, by: direction)
        updateSitePreference { $0.zoom = next }
        selectedWebTab?.applySitePreferences(reloadForDesktopChange: false)
    }

    var isJavaScriptOnForSelectedSite: Bool { shields(for: selectedTab?.url, mode: selectedMode).javaScript }

    func toggleJavaScriptForSelectedSite() {
        let enabled = isJavaScriptOnForSelectedSite
        let override: Bool? = enabled == settings.shields.disableJavaScript ? nil : !enabled
        updateProtection { $0.javaScript = override }
    }

    func toggleBlockingForSelectedSite() {
        let enabled = selectedProtection.blockingEnabled != false
        updateProtection { $0.blockingEnabled = enabled ? false : nil }
    }

    func updateProtection(reload: Bool = true, _ change: (inout SitePreferences) -> Void) {
        if selectedMode == .private, let site = selectedSite {
            var prefs = selectedProtection
            change(&prefs)
            privateProtection[site] = prefs
        } else {
            updateSitePreference(change)
        }
        guard reload else { return }
        refreshContentRulesEverywhere()
        selectedWebTab?.refreshPageScripts()
        selectedWebTab?.webView.reload()
    }

    private func refreshContentRulesEverywhere() {
        for webTab in webTabs.values { webTab.refreshContentRules() }
        activePeek?.refreshContentRules()
    }

    private func updateSitePreference(_ change: (inout SitePreferences) -> Void) {
        guard let url = selectedTab?.url else { return }
        sitePreferences.update(for: url, javaScriptDefault: !settings.shields.disableJavaScript, change)
        // Private browsing must not leave per-site traces on disk.
        if selectedMode == .normal {
            try? stateStore.save(sitePreferences, to: "site-preferences.json")
        }
    }

    // MARK: Page tools

    /// Shows the Custom Style editor for the site in front.
    var isEditingSiteStyle = false

    /// Hide Distracting Items for the page in front.
    func setHidingItems(_ on: Bool) {
        selectedWebTab?.setHidingItems(on)
    }

    var hiddenItemCountForSelectedSite: Int {
        hiddenItems(for: selectedTab?.url, mode: selectedMode).count
    }

    func restoreLastHiddenItem() {
        changeSelectedHiddenItems { $0.removeLast() }
    }

    /// Brings back everything hidden on this site without refreshing the page.
    func showHiddenItems() {
        changeSelectedHiddenItems { $0.removeAll() }
    }

    private func changeSelectedHiddenItems(_ edit: (inout [String]) -> Void) {
        guard let site = selectedSite, let url = selectedTab?.url else { return }
        let mode = selectedMode
        var items = hiddenItems(for: url, mode: mode)
        guard !items.isEmpty else { return }
        edit(&items)
        saveHiddenItems(items, on: url, mode: mode)
        for tab in webTabs.values where SiteKey.site(for: tab.url) == site {
            if tab.mode == mode || (mode == .normal && privateHiddenItems[site] == nil) {
                tab.refreshHiddenItems()
            }
        }
        if let activePeek, SiteKey.site(for: activePeek.url) == site,
           activePeek.mode == mode || (mode == .normal && privateHiddenItems[site] == nil) {
            activePeek.refreshHiddenItems()
        }
    }

    private func saveHiddenItems(_ items: [String], on url: URL, mode: BrowsingMode) {
        if mode == .private, let site = SiteKey.site(for: url) {
            privateHiddenItems[site] = items
        } else if mode == .normal {
            sitePreferences.update(for: url, javaScriptDefault: !settings.shields.disableJavaScript) { $0.hiddenSelectors = items }
            try? stateStore.save(sitePreferences, to: "site-preferences.json")
        }
    }

    /// The site's own style sheet (··· > Custom Style).
    var customCSSForSelectedSite: String { selectedSitePreferences.customCSS ?? "" }

    func setCustomCSSForSelectedSite(_ css: String) {
        updateSitePreference { $0.customCSS = css }
        selectedWebTab?.applySitePreferences(reloadForDesktopChange: false)
    }

    /// Download Video (··· menu): saves the best video on the page. A
    /// stream is saved at its highest quality; otherwise the tallest file.
    func downloadVideo() {
        guard let webTab = selectedWebTab, let pageURL = webTab.url else { return }
        let revision = webTab.readerNavigationRevision
        let lockEpoch = privateLockEpoch
        Task {
            @MainActor func isCurrent() -> Bool {
                selectedWebTab === webTab && webTab.url == pageURL && webTab.readerNavigationRevision == revision
                    && (webTab.mode == .normal || (!isPrivateLocked && privateLockEpoch == lockEpoch))
            }
            guard isCurrent() else { return }
            guard let json = try? await webTab.webView.evaluateJavaScript(PageTools.videoSources) as? String,
                  let data = json.data(using: .utf8),
                  let found = try? JSONDecoder().decode(FoundVideos.self, from: data) else {
                showToast("No video found on this page")
                return
            }
            let candidates = found.items.compactMap { item -> VideoSources.Candidate? in
                guard let url = URL(string: item.u), let kind = VideoSources.kind(of: url) else { return nil }
                return VideoSources.Candidate(url: url, kind: kind,
                                              height: VideoSources.height(in: item.l) ?? VideoSources.height(in: url.lastPathComponent))
            }
            guard isCurrent() else { return }
            let title = found.title.isEmpty ? (pageURL.host ?? "Video") : found.title
            guard !candidates.isEmpty else {
                showToast(found.blob > 0 ? "This site streams its video in a way Poyolu can't save"
                                         : "No video found on this page")
                return
            }
            guard await webTab.approveDownload(named: DownloadNamingForVideo.base(title)), isCurrent() else { return }

            // A native stream probe must never copy the browser's cookie jar,
            // auth headers or referrer. Direct files below stay inside WebKit.
            let streams = candidates.filter { $0.kind == .stream }
            if !streams.isEmpty {
                var chosen: (url: URL, bitrate: Int)?
                var locked = false
                for stream in streams.prefix(6) {
                    let text = await Self.fetchPublicPlaylist(stream.url)
                    guard isCurrent() else { return }
                    guard let text else { continue }
                    if HLSPlaylist.isProtected(text) { locked = true; continue }
                    if HLSPlaylist.isMaster(text) {
                        let best = HLSPlaylist.best(HLSPlaylist.variants(in: text, base: stream.url))
                        chosen = (stream.url, best?.bandwidth ?? 0)
                        break
                    }
                    if chosen == nil { chosen = (stream.url, 0) }
                }
                if let chosen {
                    downloads.startStream(chosen.url, bitrate: chosen.bitrate, title: title, mode: webTab.mode)
                    showToast("Downloading video in the best quality…")
                    return
                }
                if locked {
                    showToast("This video is protected and can't be saved")
                    return
                }
            }
            guard let file = VideoSources.best(candidates.filter { $0.kind == .file }) else {
                showToast("Only public HTTPS video streams can be saved")
                return
            }
            webTab.webView.startDownload(using: URLRequest(url: file.url)) { [weak self] download in
                guard let self else { return }
                self.downloads.start(download, mode: webTab.mode, view: webTab.webView)
                self.showToast("Downloading video…")
            }
        }
    }

    private struct FoundVideos: Decodable {
        struct Item: Decodable { let u: String; let l: String }
        let items: [Item]
        let blob: Int
        let title: String
    }

    private static func fetchPublicPlaylist(_ url: URL) async -> String? {
        guard url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: NoPlaylistRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let limit = 4_000_000
        let request = URLRequest(url: url, timeoutInterval: 15)
        guard let (bytes, response) = try? await session.bytes(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.expectedContentLength <= Int64(limit) else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }
        } catch { return nil }
        guard let text = String(data: data, encoding: .utf8), text.hasPrefix("#EXTM3U") else { return nil }
        return text
    }

    /// Keep the native probe on the HTTPS URL discovered in the page.
    private final class NoPlaylistRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    func copySelectedLink() {
        guard let url = selectedTab?.url else { return }
        UIPasteboard.general.url = shareable(url)
        showToast("Link copied")
    }

    func findInPage() {
        selectedWebTab?.showFind()
    }

    func showReader() {
        guard let webTab = selectedWebTab else { return }
        let request = UUID()
        readerRequest = request
        let revision = webTab.readerNavigationRevision
        let url = webTab.webView.url
        Task {
            let article = await webTab.extractReaderArticle()
            guard readerRequest == request else { return }
            readerRequest = nil
            guard selectedWebTab === webTab,
                  webTab.readerNavigationRevision == revision,
                  webTab.webView.url == url else { return }
            if let article, !article.html.isEmpty {
                readerArticle = article
            } else {
                showToast("Reader isn't available for this page")
            }
        }
    }

    func openInOtherBrowser(_ browser: ExternalBrowser) {
        guard let url = selectedTab?.url, let target = browser.url(for: url) else { return }
        UIApplication.shared.open(target)
    }

    // MARK: - History

    private func mutateHistory(_ mutation: History.Mutation, saveImmediately: Bool = false) {
        if !historyLoaded { pendingHistoryMutations.append(mutation) }
        history.apply(mutation)
        guard historyLoaded else { return }
        if saveImmediately { saveHistoryNow() } else { scheduleHistorySave() }
    }

    private func recordHistory(_ webTab: WebTab) {
        guard webTab.mode == .normal, webTab.tabID != nil, let url = webTab.url,
              AddressResolver.isStorableWebURL(url) else { return }
        mutateHistory(.visit(url, webTab.title, Date()))
    }

    func removeHistoryEntry(_ id: UUID) {
        mutateHistory(.remove(id), saveImmediately: true)
    }

    func clearHistory(since date: Date?) {
        SiteIcons.normal.clear()
        pendingTabUndo = nil
        mutateHistory(.clear(date), saveImmediately: true)
        PageShots.shared.removeAll()
    }

    /// Forget This Site: removes its history (subdomains included), its
    /// per-site settings and its cookies and website data in normal browsing.
    func forgetSite(_ site: String) async {
        SiteIcons.normal.clear()
        pendingTabUndo = nil
        mutateHistory(.forgetSite(site), saveImmediately: true)
        sitePreferences.forgetSite(site)
        try? stateStore.save(sitePreferences, to: "site-preferences.json")
        let store = SignInStores.store(for: selectedMode == .normal ? selectedTab?.profileID : profiles.preferredID)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let matching = records.filter { SiteKey.host($0.displayName, belongsTo: site) }
        await store.removeData(ofTypes: types, for: matching)
        showToast("Forgot \(site)")
    }

    func openHistoryEntry(_ entry: HistoryEntry) {
        isShowingHistory = false
        load(entry.url)
    }

    private func scheduleHistorySave() {
        historySaveTask?.cancel()
        historySaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.saveHistoryNow()
        }
    }

    /// Loads and writes history off the main thread, in submission order.
    nonisolated private static let historyQueue = DispatchQueue(label: "Poyolu.history", qos: .utility)

    /// Encodes and writes history off the main thread (it can be 10,000
    /// entries, tens of milliseconds to encode).
    private func saveHistoryNow() {
        historySaveTask?.cancel()
        historySaveTask = nil
        guard historyLoaded else { return }
        let entries = history.entries
        let store = stateStore
        Self.historyQueue.async {
            try? store.save(entries, to: "history.json")
        }
    }

    // MARK: - Content blocking

    /// At launch: reuse the lists compiled last time (milliseconds), or
    /// compile them (seconds) if the filter lists changed. Open tabs pick
    /// the lists up as soon as they're ready.
    private func startBlocking() async {
        let lists = settings.enabledFilterLists
        let restored = await blocker.restoreCompiled(enabled: lists, blockingOn: settings.contentBlocking)
        PerformanceLog.shared.mark(restored ? .blockingRestored : .blockingCacheMiss)
        if !restored {
            await blocker.compile(enabled: lists, blockingOn: settings.contentBlocking)
            PerformanceLog.shared.mark(.blockingCompiled)
        }
        if settings.contentBlocking, settings.automaticFilterUpdates, blocker.needsUpdate(enabled: lists) {
            try? await Task.sleep(for: .seconds(4))
            guard settings.automaticFilterUpdates, settings.contentBlocking, !Task.isCancelled,
                  !ProcessInfo.processInfo.isLowPowerModeEnabled || blocker.statuses.isEmpty else { return }
            await blocker.update(enabled: settings.enabledFilterLists, blockingOn: true, force: false)
        }
    }

    func recompileBlocking(download: Bool) async {
        if download {
            await blocker.update(enabled: settings.enabledFilterLists, blockingOn: settings.contentBlocking)
        } else {
            await blocker.compile(enabled: settings.enabledFilterLists, blockingOn: settings.contentBlocking)
        }
    }

    func resetShieldException(_ site: String) {
        sitePreferences.update(for: URL(string: "https://\(site)")) { $0.resetShields() }
        try? stateStore.save(sitePreferences, to: "site-preferences.json")
        for tab in webTabs.values where SiteKey.site(for: tab.url) == site {
            tab.refreshContentRules()
            tab.refreshShieldSettings()
        }
    }

    func clearProfileData(cacheOnly: Bool) async {
        SiteIcons.normal.clear()
        let store = SignInStores.store(for: profiles.preferredID)
        let types: Set<String> = cacheOnly ? [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
            : WKWebsiteDataStore.allWebsiteDataTypes()
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        showToast(cacheOnly ? "Cache cleared" : "Website data cleared")
    }

    // MARK: - Private browsing

    var canStaySignedInOnSelectedSite: Bool {
        !settings.sharePrivateWebsiteData && selectedMode == .private && AddressResolver.isStorableWebURL(selectedTab?.url)
    }

    var isSelectedSiteSignInException: Bool {
        privateStoreID(for: selectedTab?.url) != nil
    }

    /// Stay Signed In: this site's Private tabs get a dedicated persistent
    /// store, kept on this device only and separate from normal browsing.
    func toggleStaySignedInForSelectedSite() {
        guard canStaySignedInOnSelectedSite else { return }
        guard let tab = selectedTab, tab.mode == .private, let url = tab.url, let site = SiteKey.site(for: url) else { return }
        if privateSignIns.storeID(for: url) != nil {
            Task { await removePrivateSignIn(site: site) }
        } else {
            privateSignIns.add(for: url)
            savePrivateSignIns()
            // Reopen the page in the site's own store; the user signs in once more.
            load(url)
            showToast("Private sign-ins on \(site) will be kept")
        }
    }

    func removePrivateSignIn(site: String) async {
        guard let id = privateSignIns.remove(site: site) else { return }
        savePrivateSignIns()
        await deletePrivateStores([id])
    }

    func forgetAllPrivateSignIns() async {
        let ids = privateSignIns.removeAll()
        savePrivateSignIns()
        await deletePrivateStores(ids)
        showToast("Private sign-ins forgotten")
    }

    private func deletePrivateStores(_ ids: [UUID]) async {
        // A store can't be deleted while a web view uses it.
        for (tabID, webTab) in webTabs where webTab.privateStoreID.map(ids.contains) == true {
            webTab.tearDown()
            webTabs[tabID] = nil
            if let url = tabs.tab(tabID)?.url, tabs.selectedID == tabID {
                let fresh = makeWebTab(for: tabs.tab(tabID)!, storeID: nil)
                fresh.load(url)
            }
        }
        webViewRevision += 1
        for id in ids {
            try? await WKWebsiteDataStore.remove(forIdentifier: id)
        }
    }

    private func savePrivateSignIns() {
        try? stateStore.save(privateSignIns, to: "private-signins.json")
        // On-device only: keep it out of iCloud and Finder backups.
        var url = stateStore.fileURL("private-signins.json")
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// Locks Private tabs (if enabled) when Poyolu goes to the background.
    func appDidEnterBackground() {
        browserTool = nil
        leftApp = true
        scheduleSiteCleanup(immediate: true)
        saveNow()
        // Don't lose the last second of history if iOS ends Poyolu in the background.
        if historySaveTask != nil { saveHistoryNow() }
        if settings.lockPrivateTabs, !tabs.tabs(in: .private).isEmpty {
            privateLockEpoch &+= 1
            isPrivateLocked = true
            privateUnlockError = nil
        }
        if let pending = pendingPrivateDownload { resolvePrivateDownload(pending.id, allowed: false) }
    }

    func unlockPrivateTabs() async {
        guard isPrivateLocked, !privateUnlockInProgress else { return }
        privateUnlockInProgress = true
        privateUnlockError = nil
        defer { privateUnlockInProgress = false }
        let epoch = privateLockEpoch
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            privateUnlockError = (error as? LAError)?.code == .passcodeNotSet
                ? "Set a device passcode to unlock Private tabs."
                : "Device authentication is unavailable. Try again."
            return
        }
        do {
            let authenticated = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                                 localizedReason: "Unlock your Private tabs")
            if authenticated && epoch == privateLockEpoch { isPrivateLocked = false }
        } catch {
            guard epoch == privateLockEpoch else { return }
            if (error as? LAError)?.code != .userCancel {
                privateUnlockError = "Private tabs are still locked. Try again."
            }
        }
    }

    // MARK: - Backups

    func makeBackupFile() throws -> BackupFile {
        let document = BackupCodec.makeDocument(essentials: essentials, tabs: tabs, profileID: profiles.preferredID)
        return BackupFile(data: try BackupCodec.encode(document))
    }

    /// Validates a backup without changing anything.
    func prepareImport(_ data: Data) throws -> PendingImport {
        let document = try BackupCodec.decode(data)
        return PendingImport(document: document,
                             preview: BackupCodec.preview(document, current: essentials, tabs: tabs, profileID: profiles.preferredID))
    }

    /// Replaces Essentials and normal tabs with a validated backup.
    /// Private tabs stay open.
    func applyImport(_ pending: PendingImport) {
        pendingTabUndo = nil
        for tab in activeNormalTabs {
            webTabs.removeValue(forKey: tab.id)?.tearDown()
        }
        BackupCodec.apply(pending.document, to: &essentials, tabs: &tabs, profileID: profiles.preferredID)
        if tabs.selected == nil {
            tabs.open(mode: .normal, profileID: profiles.preferredID)
        }
        materializeSelectedTab()
        webViewRevision += 1
        saveEssentials()
        saveNow()
    }

    // MARK: - Sign-in profiles

    /// Explicit + action, never a request to switch accounts.
    func openInProfile(_ id: UUID?) {
        guard id == profiles.preferredID else { return }
        tabs.open(mode: .normal, profileID: id)
        syncSpaces()
        isShowingTabSwitcher = false
        scheduleSave()
    }

    @discardableResult
    func saveProfiles(_ change: (inout SignInProfiles) -> Void) -> Bool {
        var draft = profiles
        change(&draft)
        do {
            try stateStore.save(draft, to: "sign-in-profiles.json")
            let switching = profiles.preferredID != draft.preferredID
            profiles = draft
            spaces.reconcile(tabs, profiles: profiles)
            if switching {
                overviewSection = nil
                materializeSelectedTab()
                scheduleSave()
            }
            scheduleSiteCleanup()
            return true
        } catch {
            return false
        }
    }

    /// Debounce tab bursts. Re-check both the user's opt-in and *all*
    /// normal tabs (including dormant restored tabs) after WebKit returns.
    /// Never broaden a selected record name to a parent domain.
    private func scheduleSiteCleanup(immediate: Bool = false) {
        cleanupTask?.cancel()
        guard profiles.all.contains(where: { !$0.autoClear.isEmpty }) else { return }
        cleanupTask = Task { [weak self] in
            if !immediate { try? await Task.sleep(for: .milliseconds(650)) }
            guard !Task.isCancelled, let self else { return }
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            for profile in self.profiles.all where !profile.autoClear.isEmpty {
                guard !Task.isCancelled else { return }
                let store = SignInStores.store(for: profile.id)
                let records = await store.dataRecords(ofTypes: types)
                guard !Task.isCancelled else { return }
                let live = (Array(self.webTabs.values) + [self.activePeek, self.linkPreview].compactMap { $0 })
                    .filter { $0.mode == .normal && $0.profileID == profile.id }
                // A provisional page can still be redirected to this site.
                guard !live.contains(where: { $0.isLoading || $0.webView.isLoading }) else { continue }
                let hosts = live.compactMap { $0.webView.url?.host }
                let matching = records.filter { record in
                    profile.autoClear.contains(SiteKey.normalizedHost(record.displayName)) &&
                    self.profiles.mayClear(record: record.displayName, in: profile.id,
                                           tabs: self.tabs.tabs, extraHosts: hosts)
                }
                if !matching.isEmpty { await store.removeData(ofTypes: types, for: matching) }
            }
        }
    }

    // MARK: - Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            // Written on a background queue: every title change of every
            // tab lands here, and the main thread shouldn't wait on disk.
            let snapshot = SessionSnapshot(capturing: self.tabs)
            let store = self.stateStore
            Self.saveQueue.async { try? store.saveSession(snapshot) }
        }
    }

    /// One queue for every session write, so they land in order.
    nonisolated private static let saveQueue = DispatchQueue(label: "Poyolu.session", qos: .utility)

    /// Writes normal tabs to disk now (leaving the app). Private tabs are
    /// never written.
    func saveNow() {
        saveTask?.cancel()
        let snapshot = SessionSnapshot(capturing: tabs)
        let store = stateStore
        Self.saveQueue.sync { try? store.saveSession(snapshot) }
    }

    /// Encrypted DNS (Settings > Privacy & Protection > Secure DNS).
    @ObservationIgnored let secureDNS = SecureDNS()

    /// Trackers blocked per day (normal tabs only), for Settings > Privacy Report.
    private(set) var privacyReport = PrivacyReport()
    @ObservationIgnored private var privacyReportLoaded = false
    @ObservationIgnored private var privacyReportSave: Task<Void, Never>?
}

// MARK: - WebTabHost

extension BrowserModel: WebTabHost {
    var externalAppSetting: ExternalAppSetting { settings.externalApps }

    func sitePreferences(for url: URL?) -> SitePreferences {
        sitePreferences.preferences(for: url)
    }

    func desktopLayout(for url: URL?, mode: BrowsingMode) -> DesktopLayout {
        if mode == .private, let site = SiteKey.site(for: url), let layout = privateDesktopLayouts[site] {
            return layout
        }
        return sitePreferences.preferences(for: url).desktopLayout
    }

    func hiddenItems(for url: URL?, mode: BrowsingMode) -> [String] {
        if mode == .private, let site = SiteKey.site(for: url), let items = privateHiddenItems[site] {
            return items
        }
        return sitePreferences.preferences(for: url).hiddenSelectors ?? []
    }

    func webTab(_ tab: WebTab, hidItem selector: String, on url: URL) {
        var hidden = hiddenItems(for: url, mode: tab.mode)
        if !hidden.contains(selector) {
            hidden.append(selector)
            saveHiddenItems(hidden, on: url, mode: tab.mode)
        }
        // Rebuild the rules before the next navigation; the active picker commits the live change.
        tab.refreshPageScripts()
        guard let site = SiteKey.site(for: url) else { return }
        for other in webTabs.values where other !== tab && SiteKey.site(for: other.url) == site {
            if other.mode == tab.mode || (tab.mode == .normal && privateHiddenItems[site] == nil) {
                other.refreshHiddenItems()
            }
        }
    }

    func webTab(_ tab: WebTab, copiedHighlightLink url: URL) {
        UIPasteboard.general.url = url
        showToast("Link to highlight copied")
    }

    func scriptletSource(for url: URL?, mode: BrowsingMode) -> String? {
        guard shields(for: url, mode: mode).scripts else { return nil }
        return blocker.scriptletSource(for: url)
    }

    func privateStoreID(for url: URL?) -> UUID? {
        settings.privateStoreID(for: url, exceptions: privateSignIns)
    }

    func transientPrivateStore() -> WKWebsiteDataStore {
        privateSession.store(sharing: settings.sharePrivateWebsiteData) { .nonPersistent() }
    }

    func webTabPageChanged(_ webTab: WebTab) {
        guard let id = webTab.tabID, webTabs[id] === webTab, let record = tabs.tab(id),
              record.url != webTab.url || record.title != webTab.title else { return }
        if webTab.mode == .normal { markUsed(id) }
        tabs.update(id, url: webTab.url, title: webTab.title)
        if webTab.mode == .normal {
            // A finished load records the final title in recordHistory.
            // Only later title changes need to search the existing history.
            if !webTab.webView.isLoading, !webTab.title.isEmpty, let url = webTab.url {
                mutateHistory(.title(webTab.title, url))
            }
            scheduleSave()
        }
    }

    func webTabDidFinishLoad(_ webTab: WebTab) {
        recordHistory(webTab)
        if webTab.mode == .normal { scheduleSiteCleanup() }
    }

    func webTab(_ webTab: WebTab, previewFor url: URL) -> WebTab {
        if let old = linkPreview { old.tearDown() }
        let storeID = webTab.mode == .private ? privateStoreID(for: url) : nil
        let preview = WebTab(mode: webTab.mode, privateStoreID: storeID, profileID: webTab.profileID, host: self)
        preview.load(url)
        linkPreview = preview
        return preview
    }

    func existingTab(for url: URL, from source: WebTab) -> UUID? {
        guard source === selectedWebTab, let key = TabReview.key(url),
              source.mode != .private || !isPrivateLocked else { return nil }
        return tabs.tabs(in: source.mode).first {
            $0.profileID == source.profileID && $0.id != source.tabID && TabReview.key($0.url) == key
        }?.id
    }

    func webTab(_ webTab: WebTab, linkAction action: LinkAction, url: URL) {
        switch action {
        case .open:
            if webTab === selectedWebTab { load(url) } else { webTab.load(url) }
        case .publicFile:
            guard webTab === selectedWebTab, webTab.mode == .normal else { return }
            downloads.publicFile(url)
            showToast("Added to Downloads")
        case .existing:
            if let id = existingTab(for: url, from: webTab) { select(id) }
        case .openInNewTab, .background:
            guard let sourceID = webTab.tabID ?? tabs.selectedID, accessibleTab(sourceID),
                  webTab.mode != .private || !isPrivateLocked else { return }
            let foreground = action == .openInNewTab
            if let preview = linkPreview, preview.mode == webTab.mode, preview.profileID == webTab.profileID {
                linkPreview = nil
                let record = tabs.open(url: preview.url ?? url, title: preview.title, mode: webTab.mode,
                                       after: sourceID, select: foreground, profileID: webTab.profileID)
                preview.tabID = record.id
                webTabs[record.id] = preview
                webViewRevision += 1
            } else {
                tabs.open(url: url, mode: webTab.mode, after: sourceID, select: foreground, profileID: webTab.profileID)
            }
            if foreground { materializeSelectedTab() }
            else { syncSpaces(); showToast("Opened in background") }
            scheduleSave()
        case .copy:
            UIPasteboard.general.url = shareable(url)
            showToast("Link copied")
        }
    }

    func webTab(_ webTab: WebTab, couldNotUpgrade insecureURL: URL) {
        insecurePrompt = InsecurePrompt(url: insecureURL, tab: webTab)
    }

    func webTabLinkMenuEnded(_ webTab: WebTab) {
        guard let preview = linkPreview else { return }
        // The menu's action runs just after it closes: keep the preview a
        // moment longer so Open in New Tab can take it over.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.linkPreview === preview else { return }
            self.linkPreview = nil
            preview.tearDown()
            if preview.mode == .normal { self.scheduleSiteCleanup() }
        }
    }

    func webTab(_ webTab: WebTab, wantsToOpenExternal url: URL, userTapped: Bool) {
        guard webTab.mode != .private else { return }
        if userTapped {
            UIApplication.shared.open(url)
        } else {
            pendingExternalURL = url
        }
    }

    func webTab(_ webTab: WebTab, wantsNewTabWith request: URLRequest) {
        guard let url = request.url else { return }
        if let sourceID = webTab.tabID {
            openInNewTab(url, mode: webTab.mode, after: sourceID)
        } else {
            webTab.load(url) // inside Quick Peek, stay in the peek
        }
    }

    func webTab(_ webTab: WebTab, needsStore storeID: UUID?, toLoad url: URL) {
        if webTab === activePeek {
            let replacement = WebTab(mode: webTab.mode, privateStoreID: storeID, profileID: webTab.profileID, host: self)
            webTab.tearDown()
            activePeek = replacement
            replacement.load(url)
            peek = replacement
            return
        }
        guard let tabID = webTab.tabID, webTabs[tabID] === webTab, let tab = tabs.tab(tabID) else { return }
        webTab.tearDown()
        webTabs[tabID] = nil
        let replacement = makeWebTab(for: tab, storeID: storeID)
        replacement.load(url)
    }

    func webTab(_ webTab: WebTab, startedDownload download: WKDownload) {
        downloads.start(download, mode: webTab.mode, view: webTab.webView)
        if webTab.mode == .normal { showToast("Downloading…") }
    }

    func resolvePrivateDownload(_ id: UUID, allowed: Bool) {
        guard let pending = pendingPrivateDownload, pending.id == id else { return }
        pendingPrivateDownload = nil
        pending.decide(allowed)
    }

    func webTabConfirmPrivateDownload(_ webTab: WebTab, filename: String) async -> Bool {
        guard !isPrivateLocked else { return false }
        // Only one question at a time: an earlier one still waiting is
        // answered "no", so its download (and its continuation) never hangs.
        pendingPrivateDownload?.decide(false)
        return await withCheckedContinuation { continuation in
            var resumed = false
            pendingPrivateDownload = PendingPrivateDownload(filename: filename) { allowed in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: allowed)
            }
        }
    }

    // MARK: Privacy Report

    func loadPrivacyReport() {
        guard !privacyReportLoaded else { return }
        privacyReportLoaded = true
        privacyReport = stateStore.load(PrivacyReport.self, from: "privacy-report.json") ?? PrivacyReport()
    }

    fileprivate func recordBlocked(_ trackers: [String]) {
        loadPrivacyReport()
        privacyReport.record(trackers: trackers)
        privacyReportSave?.cancel()
        privacyReportSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self else { return }
            try? self.stateStore.save(self.privacyReport, to: "privacy-report.json")
        }
    }

    func clearPrivacyReport() {
        loadPrivacyReport()
        privacyReport.clear()
        try? stateStore.save(privacyReport, to: "privacy-report.json")
    }

    func webTab(_ webTab: WebTab, loadedResources resources: [(URL, FilterResourceType)], pageURL: URL) {
        guard countsResources(for: pageURL, mode: webTab.mode) else { return }
        guard let matcher = blocker.matcher else {
            // Count them once the matcher is built.
            pendingResourceCounts.append((WeakWebTab(webTab), resources, pageURL))
            if pendingResourceCounts.count > 50 { pendingResourceCounts.removeFirst() }
            scheduleMatcher()
            return
        }
        let items = resources
        Task {
            let blockedURLs = await Task.detached(priority: .utility) {
                matcher.blockedResources(items, pageURL: pageURL)
            }.value
            guard !blockedURLs.isEmpty, self.countsResources(for: pageURL, mode: webTab.mode),
                  self.blocker.matcher === matcher else { return }
            if webTab.url == pageURL {
                webTab.blockedCount += blockedURLs.count
                var counts = webTab.blockedHosts
                for url in blockedURLs {
                    if let host = url.host, counts.count < 100 || counts[host] != nil {
                        counts[host, default: 0] += 1
                    }
                }
                webTab.blockedHosts = counts
            }
            if webTab.mode == .normal {
                self.recordBlocked(blockedURLs.map { SiteKey.site(for: $0) ?? ($0.host ?? "unknown") })
            }
        }
    }

    /// Builds the tracker-count matcher a few seconds after launch rather
    /// than the moment the first page loads, so parsing the lists doesn't
    /// compete with launch and that first page for the CPU. The counts
    /// catch up as soon as it's ready.
    private func scheduleMatcher() {
        guard matcherScheduled == nil else { return }
        let delay = max(0, 4 - (CACurrentMediaTime() - launchTime))
        matcherScheduled = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let self, !Task.isCancelled else { return }
            self.matcherScheduled = nil
            self.blocker.prepareMatcher(enabled: self.settings.enabledFilterLists)
        }
    }

    private func countPendingResources() {
        let pending = pendingResourceCounts
        pendingResourceCounts = []
        for (box, resources, pageURL) in pending {
            guard let webTab = box.value, webTab.url == pageURL else { continue }
            self.webTab(webTab, loadedResources: resources, pageURL: pageURL)
        }
    }

    var passkeysAvailable: Bool { PasskeySupport.isAvailable }

    func webTabWantsTabOverview(_ webTab: WebTab) {
        guard webTab === selectedWebTab, !isShowingTabSwitcher, !isShowingSearch,
              !isShowingSettings, !isShowingLibrary, !(isPrivateLocked && webTab.mode == .private) else { return }
        // The pinch already requested a fresh thumbnail at the frozen offset.
        isShowingTabSwitcher = true
    }

    /// Opens the tab overview, refreshing the current page's picture first.
    func showTabOverview() {
        selectedWebTab?.captureSnapshot(force: true)
        isShowingTabSwitcher = true
    }

    /// Opens the tab overview on a given Space (or Private), like going to
    /// that Space's own screen.
    func showSection(_ section: TabSection) {
        overviewSection = section
        showTabOverview()
    }

    func webTabPasskeyFailed(_ webTab: WebTab) {
        guard webTab === selectedWebTab || webTab === activePeek, let url = webTab.url else { return }
        passkeyFallbackURL = url
    }

    /// Opens a page in Safari, where passkeys and Apple Passwords work natively.
    func openInSafari(_ url: URL) {
        if let safari = ExternalBrowser.safari.url(for: url) {
            UIApplication.shared.open(safari)
        }
    }
}

struct PendingImport: Identifiable {
    let id = UUID()
    let document: BackupDocument
    let preview: BackupPreview
}

/// A weak reference to a tab's web view, for work that shouldn't keep it alive.
struct WeakWebTab {
    weak var value: WebTab?
    init(_ value: WebTab) { self.value = value }
}
