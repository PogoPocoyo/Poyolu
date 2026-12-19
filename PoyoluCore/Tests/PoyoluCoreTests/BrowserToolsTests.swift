import XCTest
@testable import PoyoluCore

final class BrowserToolsTests: XCTestCase {
    func testPaste() {
        XCTAssertNil(PasteIntent.classify(" \n "))
        XCTAssertEqual(PasteIntent.classify(" example.org/path "), .link(URL(string: "https://example.org/path")!))
        XCTAssertEqual(PasteIntent.classify("1Z999AA10123456784"), .tracking("1Z999AA10123456784"))
        XCTAssertEqual(PasteIntent.classify("AB123456789AU"), .tracking("AB123456789AU"))
        XCTAssertEqual(PasteIntent.classify("123456789012"), .tracking("123456789012"))
        XCTAssertEqual(PasteIntent.classify("javascript:alert(1)"), .search("javascript:alert(1)"))
        XCTAssertEqual(PasteIntent.classify("hello world"), .search("hello world"))
    }

    func testNestedRedirectsKeepEncoding() {
        let url = URL(string: "https://www.google.com/url?q=https%3A%2F%2Fl.facebook.com%2Fl.php%3Fu%3Dhttps%253A%252F%252Fexample.org%252F%253Fx%253Da%25252Bb")!
        let links = LinkPreview.chain(url)
        XCTAssertEqual(links.count, 3)
        XCTAssertEqual(links.last?.absoluteString, "https://example.org/?x=a%2Bb")
    }

    func testUnknownAndUnsafeLinks() {
        for link in ["https://example.org/?url=https://other.org",
                     "https://www.google.com.evil.org/url?q=https://other.org",
                     "https://www.google.com/url?q=javascript:alert(1)",
                     "https://www.google.com/url?q=https://a:b@example.org",
                     "https://www.google.com/url?q=https://a.org&q=https://b.org"] {
            let url = URL(string: link)!
            XCTAssertEqual(LinkPreview.chain(url), [url])
        }
        XCTAssertTrue(LinkPreview.chain(URL(string: "file:///tmp/test")!).isEmpty)
        XCTAssertTrue(LinkPreview.shortener(URL(string: "https://bit.ly/example")!))
        for link in ["http://bit.ly/x", "https://bit.ly:8080/x", "https://bit.ly@example.org/x",
                     "https://bit.ly.local/x", "https://127.0.0.1/"] {
            XCTAssertFalse(LinkPreview.shortener(URL(string: link)!))
        }
    }

    func testProfileAndPrivateBoundaries() throws {
        var store = TabStore()
        let other = UUID()
        let secret = store.open(url: URL(string: "https://secret.example"), mode: .private)
        XCTAssertNil(NamedSession(name: "test", store: store, profile: nil, assignments: [:]))
        let work = store.open(url: URL(string: "https://work.example"), mode: .normal, profileID: other)
        let first = store.open(mode: .normal)
        let last = store.open(url: URL(string: "https://home.example"), mode: .normal)
        let space = UUID()
        let session = try XCTUnwrap(NamedSession(name: " test ", store: store, profile: nil,
            assignments: [secret.id: UUID(), work.id: UUID(), last.id: space]))
        XCTAssertEqual(session.name, "test")
        XCTAssertEqual(session.snapshot.tabs.map(\.id), [first.id, last.id])
        XCTAssertEqual(session.spaces, [last.id: space])
        let data = try JSONEncoder().encode(session)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("secret.example"))
        let decoded = try JSONDecoder().decode(NamedSession.self, from: data)
        let original = store
        _ = decoded.append(to: &store, profile: other)
        XCTAssertEqual(store, original)
        let mapping = decoded.append(to: &store, profile: nil)
        XCTAssertEqual(store.selected?.url, last.url)
        XCTAssertNotEqual(store.selectedID, last.id)
        XCTAssertEqual(mapping[try XCTUnwrap(store.selectedID)], space)
        _ = decoded.append(to: &store, profile: nil)
        XCTAssertEqual(Set(store.tabs.map(\.id)).count, 8)
        XCTAssertEqual(store.tabs(in: .private), [secret])
    }

    @available(macOS 14, *)
    func testSpaceRestorePersists() async throws {
        try await MainActor.run {
            let key = UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
            defer { defaults.removePersistentDomain(forName: key) }
            let spaces = ProfileSpaces(defaults: defaults)
            var store = TabStore()
            let a = store.open(mode: .normal)
            let b = store.open(mode: .normal)
            let target = spaces.addSpace(named: "Work")
            let home = spaces.spaces[0]
            spaces.assignRestoredTabs([a.id: home.id, b.id: target.id], store: store)
            spaces.reconcile(store, profiles: SignInProfiles())
            let reloaded = ProfileSpaces(defaults: defaults)
            XCTAssertEqual(reloaded.assignment[a.id], home.id)
            XCTAssertEqual(reloaded.assignment[b.id], target.id)
        }
    }
}
