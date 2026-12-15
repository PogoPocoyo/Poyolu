import Foundation
import XCTest
@testable import PoyoluCore

final class SignInProfilesTests: XCTestCase {
    func testProfileIdentityAndPreference() throws {
        var profiles = SignInProfiles()
        let id = try XCTUnwrap(profiles.add("  Work  "))
        XCTAssertNil(profiles.add("work"))
        XCTAssertNil(profiles.add("  "))
        XCTAssertNil(profiles.add("Default"))
        XCTAssertNil(profiles.preferredID)
        profiles.prefer(id)
        profiles.rename(id, to: "Team")
        XCTAssertEqual(profiles.label(for: id), "Team")
        profiles.prefer(UUID())
        XCTAssertEqual(profiles.preferredID, id)
        profiles.setAutoClear("Example.com", enabled: true, in: id)
        let saved = try JSONEncoder().encode(profiles)
        XCTAssertEqual(try JSONDecoder().decode(SignInProfiles.self, from: saved), profiles)
    }

    func testNewChildTabRestoreAndPrivacy() throws {
        var store = TabStore()
        let id = UUID()
        let url = try XCTUnwrap(URL(string: "https://example.org"))
        let original = store.open(url: url, mode: .normal)
        let work = store.open(url: url, mode: .normal, profileID: id)
        let child = try XCTUnwrap(store.openLink(url, from: work.id))
        let personal = try XCTUnwrap(store.openLink(url, from: original.id))
        let secret = store.open(url: url, mode: .private, profileID: id)
        XCTAssertNil(secret.profileID)
        XCTAssertNil(personal.profileID)
        XCTAssertEqual(child.profileID, id)
        let encoded = try JSONEncoder().encode(SessionSnapshot(capturing: store))
        let decoded = try JSONDecoder().decode(SessionSnapshot.self, from: encoded)
        let restored = LaunchPlanner.restore(decoded, behavior: .resumeLastNormalTab)
        XCTAssertEqual(restored.tab(child.id)?.profileID, id)
        XCTAssertNil(restored.tab(secret.id))
        XCTAssertNil(restored.tab(original.id)?.profileID)
        let backup = try BackupCodec.encode(BackupCodec.makeDocument(essentials: Essentials(), tabs: store))
        XCTAssertFalse(String(decoding: backup, as: UTF8.self).contains(id.uuidString))
    }

    func testLegacyRestoreAndPreferredStartPage() throws {
        let json = #"{"version":1,"tabs":[{"id":"D03F5490-4EF8-473E-AB41-E79E8678266A","title":""}]}"#
        let old = try JSONDecoder().decode(SessionSnapshot.self, from: Data(json.utf8))
        let id = UUID()
        let store = LaunchPlanner.restore(old, behavior: .openEssentials, newTabProfileID: id)
        XCTAssertEqual(store.tabs.count, 2)
        XCTAssertNil(store.tabs.first?.profileID)
        XCTAssertEqual(store.selected?.profileID, id)
    }

    func testCleanupOnlyExactOptedInWebKitRecordWithoutOpenTabs() throws {
        var profiles = SignInProfiles()
        let work = try XCTUnwrap(profiles.add("Work"))
        let url = try XCTUnwrap(URL(string: "https://a.example.org/"))
        let other = try XCTUnwrap(URL(string: "https://notexample.org/"))
        let personal = TabRecord(url: url, mode: .normal)
        let office = TabRecord(url: url, mode: .normal, profileID: work)
        let unrelated = TabRecord(url: other, mode: .normal, profileID: work)
        func allowed(_ site: String = "example.org", _ tabs: [TabRecord] = [], _ previews: [String] = []) -> Bool {
            profiles.mayClear(record: site, in: work, tabs: tabs, extraHosts: previews)
        }
        XCTAssertFalse(allowed())
        profiles.setAutoClear("EXAMPLE.ORG.", enabled: true, in: work)
        XCTAssertTrue(allowed("example.org", [personal, unrelated]))
        XCTAssertFalse(allowed("example.org", [office]))
        XCTAssertFalse(allowed("example.org", [], ["b.example.org"]))
        XCTAssertFalse(allowed("a.example.org"))
        XCTAssertFalse(allowed("notexample.org"))
        XCTAssertFalse(profiles.mayClear(record: "example.org", in: nil, tabs: [], extraHosts: []))
        profiles.setAutoClear("example.org", enabled: false, in: work)
        XCTAssertFalse(allowed())
    }
}
