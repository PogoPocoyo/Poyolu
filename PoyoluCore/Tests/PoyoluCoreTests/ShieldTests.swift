import XCTest
import Foundation
@testable import PoyoluCore

final class ShieldTests: XCTestCase {
    func testOnePolicyAcrossLevels() {
        var settings = BrowserSettings()
        XCTAssertEqual(settings.protectionMode, .advanced)
        XCTAssertTrue(settings.shields.dismissBanners)
        settings.lockPrivateTabs = true
        settings.shields.denyCamera = true
        settings.shields.estimates = false
        for level in [ProtectionMode.standard, .advanced, .aggressive] {
            settings.selectProtection(level)
            let policy = ShieldPolicy(settings, site: SitePreferences())
            XCTAssertTrue(policy.enabled && policy.cleanLinks && policy.popups)
            XCTAssertEqual(policy.scripts, level != .standard)
            XCTAssertEqual(policy.banners, level != .standard)
            XCTAssertEqual(settings.shields.httpsOnly, level == .aggressive)
            XCTAssertTrue(policy.denyCamera)
            XCTAssertTrue(settings.lockPrivateTabs)
            XCTAssertFalse(policy.estimates)
            XCTAssertFalse(settings.enabledFilterLists.contains("peter-lowe"))
            XCTAssertFalse(settings.enabledFilterLists.contains("easylist-cookie"))
            XCTAssertEqual(settings.enabledFilterLists.contains("ag-cookies"), level != .standard)
            XCTAssertTrue(settings.enabledFilterLists.allSatisfy { FilterListCatalog.info($0) != nil })
        }
        settings.contentBlocking = false
        let off = ShieldPolicy(settings, site: SitePreferences())
        XCTAssertFalse(off.enabled || off.scripts || off.cleanLinks || off.popups || off.estimates || off.banners)
        XCTAssertTrue(settings.shields.httpsOnly && settings.lockPrivateTabs && off.denyCamera)
    }

    func testOldPresetsAndCustomMigrateOnce() throws {
        let decoder = JSONDecoder()
        let old = try JSONSerialization.data(withJSONObject: ["enabledFilterLists": FilterListCatalog.previousAdvanced,
                                                              "protectionMode": "advanced"])
        var saved = try decoder.decode(BrowserSettings.self, from: old)
        saved.migrateShields(cleanLinks: false, banners: true, httpsOnly: true, manual: false)
        XCTAssertEqual(saved.protectionMode, .custom)
        XCTAssertTrue(saved.shields.httpsOnly)
        XCTAssertFalse(saved.shields.cleanLinks)
        XCTAssertFalse(saved.enabledFilterLists.contains("peter-lowe"))
        var restored = try decoder.decode(BrowserSettings.self, from: JSONEncoder().encode(saved))
        restored.migrateShields(cleanLinks: true, banners: false, httpsOnly: false, manual: false)
        XCTAssertEqual(saved, restored)

        let manual = Data(#"{"contentBlocking":false,"enabledFilterLists":["custom-1","peter-lowe","easylist-cookie"],"protectionMode":"custom","pageFiltering":false}"#.utf8)
        var custom = try decoder.decode(BrowserSettings.self, from: manual)
        custom.migrateShields(cleanLinks: nil, banners: false, httpsOnly: true, manual: true)
        XCTAssertEqual(custom.enabledFilterLists, ["custom-1", "peter-lowe", "easylist-cookie"])
        XCTAssertFalse(custom.pageFiltering || custom.contentBlocking || custom.shields.dismissBanners)
        custom.setFilter("ag-cookies", enabled: true)
        XCTAssertEqual(custom.enabledFilterLists, ["custom-1", "peter-lowe", "ag-cookies"])
        custom.setFilter("easylist-cookie", enabled: true)
        XCTAssertFalse(custom.enabledFilterLists.contains("ag-cookies"))
    }

    func testSiteOverrideResetKeepsPresentation() {
        let url = URL(string: "https://www.example.org/")!
        var sites = SitePreferenceStore()
        sites.update(for: url) {
            $0.zoom = 1.25
            $0.hiddenSelectors = [".banner"]
            $0.denyMicrophone = true
            $0.blockingEnabled = false
            $0.javaScript = false
        }
        XCTAssertEqual(sites.shieldExceptions, ["example.org"])
        let policy = ShieldPolicy(BrowserSettings(), site: sites.preferences(for: url))
        XCTAssertFalse(policy.enabled || policy.estimates || policy.javaScript)
        XCTAssertTrue(policy.denyMicrophone)
        sites.update(for: url) { $0.resetShields() }
        XCTAssertTrue(sites.shieldExceptions.isEmpty)
        XCTAssertEqual(sites.preferences(for: url).hiddenSelectors, [".banner"])
        XCTAssertEqual(sites.zoom(for: url), 1.25)
        sites.update(for: url, javaScriptDefault: false) { $0.javaScript = true }
        XCTAssertEqual(sites.preferences(for: url).javaScript, true)
    }

    func testCompilationInputsAndDeduplication() {
        var settings = BrowserSettings()
        let plan = ShieldRules(settings)
        settings.shields.estimates = false
        settings.shields.cleanLinks = false
        XCTAssertEqual(ShieldRules(settings), plan)
        settings.shields.cosmetic = false
        settings.shields.stopPopups = false
        settings.shields.video = false
        XCTAssertNotEqual(ShieldRules(settings).fingerprint, plan.fingerprint)
        var parsed = FilterParser.parse("||ads.test^\n||popup.test^$popup\nnews.test##.ad")
        parsed.append(FilterParser.parse("||ads.test^\nnews.test##.ad"))
        ShieldRules(settings).apply(to: &parsed, ids: [])
        XCTAssertEqual(parsed.effectiveNetwork.count, 1)
        XCTAssertTrue(parsed.cosmetic.isEmpty)
        XCTAssertTrue(parsed.scriptlets.isEmpty)
    }
}
