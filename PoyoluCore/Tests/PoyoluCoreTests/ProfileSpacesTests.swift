import XCTest
@testable import PoyoluCore

@available(macOS 14, *)
final class ProfileSpacesTests: XCTestCase {
    func testMixedGroupsSplitOnceAndSurviveRestart() async throws {
        try await MainActor.run {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            var profiles = SignInProfiles()
            let work = try XCTUnwrap(profiles.add("Office"))
            var tabs = TabStore()
            let url = URL(string: "https://example.org/account")!
            let home = tabs.open(url: url, mode: .normal)
            let first = tabs.open(url: url, mode: .normal, profileID: work)
            let second = tabs.open(url: url, mode: .normal, profileID: work)
            let old = UUID()
            struct Legacy: Encodable {
                let spaces: [ProfileSpaces.Space]
                let currentID: UUID
                let assignment, lastSelected: [UUID: UUID]
            }
            let legacy = Legacy(spaces: [.init(id: old, name: "Reading", hue: 111, tinted: true)],
                                currentID: old, assignment: [home.id: old, first.id: old, second.id: old],
                                lastSelected: [old: first.id])
            defaults.set(try JSONEncoder().encode(legacy), forKey: "poyolu.spaces.v1")
            let spaces = ProfileSpaces(defaults: defaults)
            spaces.reconcile(tabs, profiles: profiles)
            spaces.resolveSelection(&tabs)
            XCTAssertEqual(tabs.selectedID, home.id)
            XCTAssertEqual(spaces.currentID, old)
            XCTAssertEqual(spaces.visibleTabs(in: tabs), [home])
            profiles.prefer(work)
            spaces.reconcile(tabs, profiles: profiles)
            spaces.resolveSelection(&tabs)
            XCTAssertEqual(spaces.spaces.count, 1)
            XCTAssertEqual(spaces.current.name, "Reading")
            XCTAssertEqual(spaces.current.tinted, true)
            XCTAssertNotEqual(spaces.currentID, old)
            XCTAssertEqual(tabs.selectedID, first.id)
            XCTAssertEqual(spaces.visibleTabs(in: tabs), [first, second])
            XCTAssertNil(spaces.space(old))
            spaces.setCurrent(old)
            XCTAssertEqual(spaces.space(spaces.currentID), spaces.current)
            XCTAssertNotEqual(spaces.currentID, old)
            let clone = spaces.currentID
            spaces.move(tabID: home.id, to: clone)
            spaces.move(tabID: first.id, to: old)
            spaces.remove(clone)
            XCTAssertEqual(spaces.assignment[home.id], old)
            XCTAssertEqual(spaces.assignment[first.id], clone)
            XCTAssertEqual(spaces.spaces.count, 1)
            let extra = spaces.addSpace(named: "A")
            spaces.move(tabID: first.id, to: extra.id)
            spaces.didSelect(tabID: first.id)
            var relaunched = LaunchPlanner.restore(SessionSnapshot(capturing: tabs), behavior: .resumeLastNormalTab)
            let restored = ProfileSpaces(defaults: defaults)
            restored.reconcile(relaunched, profiles: profiles)
            XCTAssertEqual(restored.currentID, extra.id)
            XCTAssertEqual(restored.spaces.map(\.id), [clone, extra.id])
            XCTAssertEqual(relaunched.tab(first.id), first)
            restored.remove(extra.id)
            XCTAssertEqual(restored.assignment[first.id], clone)
            profiles.prefer(nil)
            restored.reconcile(relaunched, profiles: profiles)
            restored.resolveSelection(&relaunched)
            XCTAssertEqual(relaunched.selected, home)
            XCTAssertEqual(restored.spaces.map(\.id), [old])
        }
    }

    func testPrivateIsIndependentAndEmptyProfileGetsOneStartPage() async throws {
        try await MainActor.run {
            let suite = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            var profiles = SignInProfiles()
            let work = try XCTUnwrap(profiles.add("Office"))
            var tabs = TabStore()
            let home = tabs.open(mode: .normal)
            let secret = tabs.open(mode: .private)
            let spaces = ProfileSpaces(defaults: defaults)
            profiles.prefer(work)
            spaces.reconcile(tabs, profiles: profiles)
            spaces.resolveSelection(&tabs)
            XCTAssertEqual(spaces.spaces.count, 1)
            XCTAssertEqual(spaces.current.name, "Office")
            XCTAssertNil(spaces.assignment[secret.id])
            XCTAssertEqual(tabs.selected, secret)
            tabs.close(secret.id)
            spaces.resolveSelection(&tabs, returningFromPrivate: true)
            let start = try XCTUnwrap(tabs.selected)
            XCTAssertEqual(start.profileID, work)
            XCTAssertNil(start.url)
            XCTAssertEqual(spaces.spaceID(for: start.id), spaces.currentID)
            for owner in [nil, work, nil, work] {
                profiles.prefer(owner)
                spaces.reconcile(tabs, profiles: profiles)
                spaces.resolveSelection(&tabs)
                XCTAssertEqual(tabs.selected, owner == nil ? home : start)
            }
            XCTAssertEqual(tabs.tabs.count, 2)
        }
    }

    func testBackupOnlyReplacesCurrentProfile() throws {
        var tabs = TabStore()
        let home = tabs.open(url: URL(string: "https://home.example"), mode: .normal)
        let id = UUID()
        let work = tabs.open(url: URL(string: "https://work.example"), mode: .normal, profileID: id)
        let secret = tabs.open(mode: .private)
        var essentials = Essentials()
        let backup = BackupCodec.makeDocument(essentials: essentials, tabs: tabs, profileID: id)
        XCTAssertEqual(backup.tabs.map(\.url), [work.url!])
        XCTAssertEqual(BackupCodec.preview(backup, current: essentials, tabs: tabs, profileID: id).currentNormalTabCount, 1)
        BackupCodec.apply(backup, to: &essentials, tabs: &tabs, profileID: id)
        XCTAssertEqual(tabs.tab(home.id), home)
        XCTAssertNil(tabs.tab(work.id))
        XCTAssertEqual(tabs.selected, secret)
        XCTAssertEqual(tabs.tabs.filter { $0.profileID == id }.map(\.url), [work.url])
    }
}
