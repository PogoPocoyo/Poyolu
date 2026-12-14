import Foundation
import XCTest
@testable import PoyoluCore

final class NewToolsTests: XCTestCase {
    func testLinkCleaner() {
        let url = URL(string: "https://example.com/a?id=5&utm_source=x&utm_medium=y&fbclid=abc&q=a%20b#top")!
        XCTAssertEqual(LinkCleaner.clean(url).absoluteString, "https://example.com/a?id=5&q=a%20b#top")
        let only = URL(string: "https://example.com/?gclid=1")!
        XCTAssertEqual(LinkCleaner.clean(only).absoluteString, "https://example.com/")
        let clean = URL(string: "https://example.com/?page=2")!
        XCTAssertEqual(LinkCleaner.clean(clean), clean)
        XCTAssertEqual(LinkCleaner.clean(URL(string: "mailto:a@b.c?utm_source=x")!).absoluteString, "mailto:a@b.c?utm_source=x")
    }

    func testCalculator() {
        XCTAssertEqual(Calculator.evaluate("2+3*4"), 14)
        XCTAssertEqual(Calculator.evaluate("(2+3)×4"), 20)
        XCTAssertEqual(Calculator.evaluate("2^10"), 1024)
        XCTAssertEqual(Calculator.evaluate("-2^2"), -4)
        XCTAssertEqual(Calculator.evaluate("(-2)^2"), 4)
        XCTAssertEqual(Calculator.evaluate("2^-2"), 0.25)
        XCTAssertEqual(Calculator.evaluate("2^3^2"), 512)
        XCTAssertEqual(Calculator.evaluate("2^50%"), sqrt(2))
        XCTAssertEqual(Calculator.evaluate("50%*80"), 40)
        XCTAssertEqual(Calculator.evaluate("-3 + 1"), -2)
        XCTAssertEqual(Calculator.evaluate("1,000/4"), 250)
        XCTAssertNil(Calculator.evaluate("42"))
        XCTAssertNil(Calculator.evaluate("2+"))
        XCTAssertNil(Calculator.evaluate("weather"))
        XCTAssertNil(Calculator.evaluate("1/0"))
        XCTAssertEqual(Calculator.format(0.1 + 0.2), "0.3")
        XCTAssertEqual(Calculator.format(14), "14")
    }

    func testPrivacyReport() {
        var report = PrivacyReport()
        let calendar = Calendar(identifier: .gregorian)
        let today = Date(timeIntervalSince1970: 1_765_584_000)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let old = calendar.date(byAdding: .day, value: -10, to: today)!
        report.record(trackers: ["old.com"], on: old, calendar: calendar)
        report.record(trackers: ["a.com", "b.com", "a.com"], on: yesterday, calendar: calendar)
        report.record(trackers: ["a.com"], on: today, calendar: calendar)
        XCTAssertEqual(report.weekTotal(ending: today, calendar: calendar), 4)
        XCTAssertEqual(report.week(ending: today, calendar: calendar).map(\.count), [0, 0, 0, 0, 0, 3, 1])
        XCTAssertEqual(report.topTrackers(ending: today, calendar: calendar).map(\.site), ["a.com", "b.com"])
    }

    func testSitePreferencesKeepCSSAndHiddenItems() {
        var store = SitePreferenceStore()
        let url = URL(string: "https://news.example.com/a")!
        store.update(for: url) { $0.customCSS = "body { font-size: 20px }"; $0.hiddenSelectors = ["#ad"] }
        XCTAssertEqual(store.preferences(for: url).hiddenSelectors, ["#ad"])
        store.update(for: url) { $0.customCSS = "  "; $0.hiddenSelectors = [] }
        XCTAssertTrue(store.sites.isEmpty)
    }
}
