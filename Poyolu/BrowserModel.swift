import Foundation
import Observation
import PoyoluCore
import UIKit

/// The app's state: tabs, Essentials, settings and the live web views.
/// Pure rules live in PoyoluCore; this class wires them to WebKit and disk.
@MainActor
@Observable
final class BrowserModel {
    private(set) var tabs: TabStore
    private(set) var essentials: Essentials
    private(set) var settings: BrowserSettings

    /// The Quick Peek sheet's web view, if one is open.
    var peek: WebTab?
    var isShowingTabSwitcher = false
    var isShowingSettings = false
    /// A non-web link a page asked to open, waiting for the user's answer.
    var pendingExternalURL: URL?
    /// Incremented to ask the address bar to take focus (e.g. for a new tab).
    private(set) var addressFocusRequest = 0

    @ObservationIgnored private var webTabs: [UUID: WebTab] = [:]
    @ObservationIgnored private var peekSourceID: UUID?
    @ObservationIgnored private var activePeek: WebTab?
    @ObservationIgnored private var adoptPeekOnDismiss = false
    @ObservationIgnored private let stateStore: StateStore
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(stateStore: StateStore = BrowserModel.defaultStateStore()) {
        self.stateStore = stateStore
        let settings = stateStore.loadSettings()
        self.settings = settings
        essentials = stateStore.loadEssentials()
        tabs = LaunchPlanner.restore(stateStore.loadSession(), behavior: settings.launchBehavior)
        materializeSelectedTab()
    }

    nonisolated static func defaultStateStore() -> StateStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return StateStore(directory: base.appendingPathComponent("Poyolu", isDirectory: true))
    }

    func updateSettings(_ change: (inout BrowserSettings) -> Void) {
        change(&settings)
        try? stateStore.saveSettings(settings)
    }

    // MARK: - Selected tab

    var selectedTab: TabRecord? { tabs.selected }

    var selectedMode: BrowsingMode { tabs.selected?.mode ?? .normal }

    /// The live web view of the selected tab, or nil when it shows Essentials.
    var selectedWebTab: WebTab? {
        guard let id = tabs.selectedID else { return nil }
        return webTabs[id]
    }

    func webTab(for id: UUID) -> WebTab? { webTabs[id] }

    /// Creates the selected tab's web view if it has a page but no live view
    /// yet, e.g. a tab restored at launch. Its URL loads fresh.
    private func materializeSelectedTab() {
        guard let tab = tabs.selected, webTabs[tab.id] == nil, let url = tab.url else { return }
        let webTab = makeWebTab(for: tab)
        webTab.load(url)
    }

    private func makeWebTab(for tab: TabRecord) -> WebTab {
        let webTab = WebTab(mode: tab.mode)
        attach(webTab, to: tab.id)
        return webTab
    }

    private func attach(_ webTab: WebTab, to tabID: UUID) {
        webTab.tabID = tabID
        webTab.onPageChange = { [weak self] webTab in self?.pageChanged(webTab) }
        webTab.onPeekLink = { [weak self] url, source in self?.startPeek(url, from: source) }
        webTab.onExternalURL = { [weak self] url in self?.pendingExternalURL = url }
        webTabs[tabID] = webTab
    }

    private func pageChanged(_ webTab: WebTab) {
        guard let id = webTab.tabID else { return }
        tabs.update(id, url: webTab.url, title: webTab.title)
        if webTab.mode == .normal { scheduleSave() }
    }

    // MARK: - Navigation

    /// Handles text submitted from the address bar.
    func submitAddress(_ text: String) {
        guard let input = AddressResolver.resolve(text, engine: settings.searchEngine) else { return }
        load(input.url)
    }

    /// Loads a URL in the selected tab, opening a normal tab if none exists.
    func load(_ url: URL) {
        if tabs.selected == nil { tabs.open(mode: .normal) }
        guard let tab = tabs.selected else { return }
        let webTab = webTabs[tab.id] ?? makeWebTab(for: tab)
        tabs.update(tab.id, url: url, title: "")
        webTab.load(url)
        if tab.mode == .normal { scheduleSave() }
    }

    func goBack() { selectedWebTab?.goBack() }
    func goForward() { selectedWebTab?.goForward() }
    func reloadOrStop() { selectedWebTab?.reloadOrStop() }

    // MARK: - Tabs

    func newTab(mode: BrowsingMode) {
        tabs.open(mode: mode)
        isShowingTabSwitcher = false
        addressFocusRequest += 1
        scheduleSave()
    }

    func select(_ id: UUID) {
        tabs.select(id)
        materializeSelectedTab()
        isShowingTabSwitcher = false
        scheduleSave()
    }

    func close(_ id: UUID) {
        webTabs.removeValue(forKey: id)?.tearDown()
        tabs.close(id)
        if tabs.tabs.isEmpty { tabs.open(mode: .normal) }
        materializeSelectedTab()
        scheduleSave()
    }

    // MARK: - Quick Peek

    private func startPeek(_ url: URL, from source: WebTab) {
        if source === activePeek {
            // A long-press inside the peek moves the peek along.
            source.load(url)
            return
        }
        activePeek?.tearDown()
        let peekTab = WebTab(mode: source.mode)
        peekTab.onPeekLink = { [weak self] url, tab in self?.startPeek(url, from: tab) }
        peekTab.onExternalURL = { [weak self] url in self?.pendingExternalURL = url }
        peekSourceID = source.tabID
        adoptPeekOnDismiss = false
        activePeek = peekTab
        peekTab.load(url)
        peek = peekTab
    }

    /// Dismisses the peek; once the sheet is gone, its page moves into a new
    /// tab next to its source, in the source's mode, without reloading.
    func openPeekInTab() {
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
        defer {
            adoptPeekOnDismiss = false
            peekSourceID = nil
        }
        guard adoptPeekOnDismiss, let url = peekTab.url else {
            peekTab.tearDown()
            return
        }
        let record = tabs.openLink(url, title: peekTab.title, from: peekSourceID ?? UUID())
            ?? tabs.open(url: url, title: peekTab.title, mode: peekTab.mode)
        attach(peekTab, to: record.id)
        if record.mode == .normal { scheduleSave() }
    }

    // MARK: - Essentials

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
        } else {
            _ = try? essentials.add(url: url, title: tab.title)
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

    // MARK: - Backups

    func makeBackupFile() throws -> BackupFile {
        let document = BackupCodec.makeDocument(essentials: essentials, tabs: tabs)
        return BackupFile(data: try BackupCodec.encode(document))
    }

    /// Validates a backup without changing anything.
    func prepareImport(_ data: Data) throws -> PendingImport {
        let document = try BackupCodec.decode(data)
        return PendingImport(document: document,
                             preview: BackupCodec.preview(document, current: essentials, tabs: tabs))
    }

    /// Replaces Essentials and normal tabs with a validated backup.
    /// Private tabs stay open.
    func applyImport(_ pending: PendingImport) {
        for tab in tabs.tabs(in: .normal) {
            webTabs.removeValue(forKey: tab.id)?.tearDown()
        }
        BackupCodec.apply(pending.document, to: &essentials, tabs: &tabs)
        if tabs.selected == nil {
            if let first = tabs.tabs.first { tabs.select(first.id) } else { tabs.open(mode: .normal) }
        }
        materializeSelectedTab()
        saveEssentials()
        saveNow()
    }

    // MARK: - Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Writes normal tabs to disk. Private tabs are never written.
    func saveNow() {
        saveTask?.cancel()
        try? stateStore.saveSession(SessionSnapshot(capturing: tabs))
    }
}

struct PendingImport: Identifiable {
    let id = UUID()
    let document: BackupDocument
    let preview: BackupPreview
}
