import XCTest
@testable import PoyoluCore

final class SessionTests: XCTestCase {
    let a = URL(string: "https://a.example/page")!
    let b = URL(string: "https://b.example/")!
    let secret = URL(string: "https://private-secret.example/inbox")!

    func makeMixedStore() -> (TabStore, normalSelected: UUID) {
        var store = TabStore()
        store.open(url: a, title: "A", mode: .normal)
        let selected = store.open(url: b, title: "B", mode: .normal)
        store.open(mode: .normal) // an Essentials tab
        store.select(selected.id)
        store.open(url: secret, title: "Secret Inbox", mode: .private)
        return (store, selected.id)
    }

    func testSnapshotKeepsNormalTabsOnly() throws {
        let (store, normalSelected) = makeMixedStore()
        let snapshot = SessionSnapshot(capturing: store)
        XCTAssertEqual(snapshot.tabs.map(\.url), [a, b, nil])
        XCTAssertEqual(snapshot.selectedTabID, normalSelected,
                       "with a Private tab selected, the last normal tab is remembered")

        let json = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        XCTAssertFalse(json.contains("private-secret"))
        XCTAssertFalse(json.contains("Secret Inbox"))
    }

    func testResumeRestoresURLsAndSelection() {
        let (store, normalSelected) = makeMixedStore()
        let snapshot = SessionSnapshot(capturing: store)
        let restored = LaunchPlanner.restore(snapshot, behavior: .resumeLastNormalTab)
        XCTAssertEqual(restored.tabs.map(\.url), [a, b, nil])
        XCTAssertTrue(restored.tabs.allSatisfy { $0.mode == .normal })
        XCTAssertEqual(restored.selectedID, normalSelected)
        XCTAssertEqual(restored.selected?.title, "B")
    }

    func testOpenEssentialsKeepsTabsAndReusesBlankTab() {
        let (store, _) = makeMixedStore()
        let snapshot = SessionSnapshot(capturing: store)
        let restored = LaunchPlanner.restore(snapshot, behavior: .openEssentials)
        XCTAssertEqual(restored.tabs.count, 3, "normal tabs are preserved")
        XCTAssertNil(restored.selected?.url, "an Essentials tab is selected")
        XCTAssertEqual(restored.selectedID, snapshot.tabs[2].id, "the existing blank tab is reused")
    }

    func testOpenEssentialsAddsBlankTabWhenNeeded() {
        var store = TabStore()
        store.open(url: a, mode: .normal)
        let restored = LaunchPlanner.restore(SessionSnapshot(capturing: store), behavior: .openEssentials)
        XCTAssertEqual(restored.tabs.count, 2)
        XCTAssertEqual(restored.tabs.first?.url, a)
        XCTAssertNil(restored.selected?.url)
    }

    func testFirstLaunchAndMissingSelection() {
        let fresh = LaunchPlanner.restore(nil, behavior: .resumeLastNormalTab)
        XCTAssertEqual(fresh.tabs.count, 1)
        XCTAssertNil(fresh.selected?.url)

        let snapshot = SessionSnapshot(tabs: [SavedTab(id: UUID(), url: a, title: "A")], selectedTabID: UUID())
        let restored = LaunchPlanner.restore(snapshot, behavior: .resumeLastNormalTab)
        XCTAssertEqual(restored.selected?.url, a, "falls back to the last tab")
    }

    func testOnlyPrivateTabsOpenProducesEmptySnapshot() {
        var store = TabStore()
        store.open(url: secret, title: "Secret", mode: .private)
        let snapshot = SessionSnapshot(capturing: store)
        XCTAssertTrue(snapshot.tabs.isEmpty)
        XCTAssertNil(snapshot.selectedTabID)
    }

    func testSettingsDefaultsAndTolerantDecoding() throws {
        XCTAssertEqual(BrowserSettings().launchBehavior, .resumeLastNormalTab)
        let partial = try JSONDecoder().decode(BrowserSettings.self, from: Data(#"{"launchBehavior":"openEssentials","searchEngine":"nope"}"#.utf8))
        XCTAssertEqual(partial.launchBehavior, .openEssentials)
        XCTAssertEqual(partial.searchEngine, .duckDuckGo)
    }
}

final class BackupTests: XCTestCase {
    let a = URL(string: "https://a.example/")!
    let b = URL(string: "https://b.example/x?y=1")!
    let secret = URL(string: "https://private-secret.example/inbox")!
    let date = Date(timeIntervalSince1970: 1_800_000_000)

    func makeState() throws -> (Essentials, TabStore) {
        var essentials = Essentials()
        try essentials.add(url: a, title: "Alpha")
        var store = TabStore()
        store.open(url: a, title: "A tab", mode: .normal)
        store.open(url: b, title: "B tab", mode: .normal)
        store.open(mode: .normal)
        store.open(url: secret, title: "Secret Inbox", mode: .private)
        return (essentials, store)
    }

    func testRoundTripAndPrivateExclusion() throws {
        let (essentials, store) = try makeState()
        let document = BackupCodec.makeDocument(essentials: essentials, tabs: store, now: date)
        let data = try BackupCodec.encode(document)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("private-secret"))
        XCTAssertFalse(json.contains("Secret Inbox"))
        XCTAssertTrue(json.contains(#""format" : "app.poyolu.backup""#))
        XCTAssertTrue(json.contains(#""version" : 1"#))

        let decoded = try BackupCodec.decode(data)
        XCTAssertEqual(decoded, document)
        XCTAssertEqual(decoded.essentials.map(\.url), [a])
        XCTAssertEqual(decoded.tabs.map(\.url), [a, b], "Essentials-page tabs aren't backed up")
        XCTAssertEqual(decoded.selectedTabIndex, nil, "the selected tab was Private, then the blank tab")

        var targetEssentials = Essentials()
        var targetStore = TabStore()
        let livePrivate = targetStore.open(url: secret, mode: .private)
        targetStore.open(url: URL(string: "https://old.example")!, mode: .normal)
        BackupCodec.apply(decoded, to: &targetEssentials, tabs: &targetStore)
        XCTAssertEqual(targetEssentials.pins.map(\.title), ["Alpha"])
        XCTAssertEqual(targetStore.tabs(in: .normal).map(\.url), [a, b])
        XCTAssertEqual(targetStore.tabs(in: .private).map(\.id), [livePrivate.id], "Private tabs are untouched")
    }

    func testSelectedTabRoundTrips() throws {
        var store = TabStore()
        store.open(url: a, mode: .normal)
        let selected = store.open(url: b, mode: .normal)
        store.open(url: a, mode: .normal)
        store.select(selected.id)
        let document = BackupCodec.makeDocument(essentials: Essentials(), tabs: store, now: date)
        XCTAssertEqual(document.selectedTabIndex, 1)

        var essentials = Essentials()
        var target = TabStore()
        BackupCodec.apply(try BackupCodec.decode(BackupCodec.encode(document)), to: &essentials, tabs: &target)
        XCTAssertEqual(target.selected?.url, b)
    }

    func testPreviewDescribesWhatWillBeReplaced() throws {
        let (essentials, store) = try makeState()
        let document = BackupCodec.makeDocument(essentials: essentials, tabs: store, now: date)
        let preview = BackupCodec.preview(document, current: Essentials(), tabs: store)
        XCTAssertEqual(preview.essentials.count, 1)
        XCTAssertEqual(preview.tabs.count, 2)
        XCTAssertEqual(preview.currentEssentialsCount, 0)
        XCTAssertEqual(preview.currentNormalTabCount, 3)
        XCTAssertEqual(preview.createdAt, date)
    }

    func testInvalidImportsAreRejected() throws {
        let valid = try BackupCodec.encode(BackupDocument(createdAt: date, essentials: [.init(title: "A", url: a)], tabs: [], selectedTabIndex: nil))
        let validJSON = String(decoding: valid, as: UTF8.self)

        func assertRejects(_ text: String, _ expected: BackupError, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertThrowsError(try BackupCodec.decode(Data(text.utf8)), file: file, line: line) { error in
                XCTAssertEqual(error as? BackupError, expected, file: file, line: line)
            }
        }

        assertRejects("not json", .notJSON)
        assertRejects("[1,2,3]", .notJSON)
        assertRejects("{}", .notAPoyoluBackup)
        assertRejects(validJSON.replacingOccurrences(of: "app.poyolu.backup", with: "other.app"), .notAPoyoluBackup)
        assertRejects(validJSON.replacingOccurrences(of: #""version" : 1"#, with: #""version" : 2"#), .unsupportedVersion(2))
        assertRejects(validJSON.replacingOccurrences(of: #""version" : 1"#, with: #""version" : 0"#), .unsupportedVersion(0))
        assertRejects(validJSON.replacingOccurrences(of: "https://a.example/", with: "javascript:alert(1)"),
                      .invalidItem(section: "Essentials", index: 0))
        assertRejects(validJSON.replacingOccurrences(of: #""createdAt" : "#, with: #""createdAt" : 5, "x" : "#),
                      .notAPoyoluBackup)
        assertRejects(validJSON.replacingOccurrences(of: #""tabs" : ["#, with: #""selectedTabIndex" : 4, "tabs" : ["#),
                      .invalidSelection)
        XCTAssertNoThrow(try BackupCodec.decode(valid))
    }

    func testFailedImportLeavesStateUntouched() throws {
        let (essentials, store) = try makeState()
        var currentEssentials = essentials
        var currentStore = store
        // The app only calls apply() after decode() succeeds.
        func importFile(_ data: Data) {
            guard let document = try? BackupCodec.decode(data) else { return }
            BackupCodec.apply(document, to: &currentEssentials, tabs: &currentStore)
        }
        importFile(Data(#"{"format":"app.poyolu.backup","version":1,"createdAt":"2027-01-01T00:00:00Z","essentials":[{"title":"ok","url":"https://ok.example"},{"title":"bad","url":"ftp://bad"}],"tabs":[]}"#.utf8))
        XCTAssertEqual(currentEssentials, essentials)
        XCTAssertEqual(currentStore, store)
    }
}

final class StateStoreTests: XCTestCase {
    var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("PoyoluTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testPersistenceRoundTrip() throws {
        let store = StateStore(directory: directory)
        XCTAssertEqual(store.loadEssentials(), Essentials())
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.loadSettings(), BrowserSettings())

        var essentials = Essentials()
        try essentials.add(url: URL(string: "https://one.example")!, title: "One")
        try essentials.add(url: URL(string: "https://two.example")!, title: "Two")
        essentials.move(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        try store.saveEssentials(essentials)

        var tabs = TabStore()
        let normal = tabs.open(url: URL(string: "https://n.example")!, title: "N", mode: .normal)
        tabs.open(url: URL(string: "https://private-secret.example")!, title: "Secret", mode: .private)
        try store.saveSession(SessionSnapshot(capturing: tabs))

        let settings = BrowserSettings(launchBehavior: .openEssentials, searchEngine: .startpage)
        try store.saveSettings(settings)

        let reopened = StateStore(directory: directory)
        XCTAssertEqual(reopened.loadEssentials(), essentials)
        XCTAssertEqual(reopened.loadEssentials().pins.map(\.title), ["Two", "One"])
        XCTAssertEqual(reopened.loadSession()?.tabs.map(\.id), [normal.id])
        XCTAssertEqual(reopened.loadSession()?.selectedTabID, normal.id)
        XCTAssertEqual(reopened.loadSettings(), settings)

        // Nothing written to disk mentions the Private tab.
        for file in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            let text = try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8)
            XCTAssertFalse(text.contains("private-secret"), file)
            XCTAssertFalse(text.contains("Secret"), file)
        }
    }

    func testCorruptFilesFallBackToDefaults() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for name in ["essentials.json", "session.json", "settings.json"] {
            try Data("garbage".utf8).write(to: directory.appendingPathComponent(name))
        }
        let store = StateStore(directory: directory)
        XCTAssertEqual(store.loadEssentials(), Essentials())
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.loadSettings(), BrowserSettings())
    }
}
