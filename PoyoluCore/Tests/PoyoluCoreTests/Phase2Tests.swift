import XCTest
@testable import PoyoluCore

final class SiteKeyTests: XCTestCase {
    func testSites() {
        XCTAssertEqual(SiteKey.site(forHost: "mail.example.com"), "example.com")
        XCTAssertEqual(SiteKey.site(forHost: "Example.COM."), "example.com")
        XCTAssertEqual(SiteKey.site(forHost: "news.bbc.co.uk"), "bbc.co.uk")
        XCTAssertEqual(SiteKey.site(forHost: "user.github.io"), "user.github.io")
        XCTAssertEqual(SiteKey.site(forHost: "a.b.user.github.io"), "user.github.io")
        XCTAssertEqual(SiteKey.site(forHost: "localhost"), "localhost")
        XCTAssertEqual(SiteKey.site(forHost: "192.168.1.20"), "192.168.1.20")
        XCTAssertTrue(SiteKey.host("a.b.example.com", belongsTo: "example.com"))
        XCTAssertFalse(SiteKey.host("notexample.com", belongsTo: "example.com"))
    }
}

final class HistoryTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testRecordsNormalOnlyAndDeduplicates() {
        var history = History()
        let url = URL(string: "https://a.example/x")!
        history.recordVisit(url: url, title: "A", mode: .normal, at: t0)
        history.recordVisit(url: url, title: "A again", mode: .normal, at: t0.addingTimeInterval(5))
        history.recordVisit(url: URL(string: "https://secret.example")!, title: "Secret", mode: .private, at: t0)
        history.recordVisit(url: URL(string: "about:blank")!, title: "", mode: .normal, at: t0)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(history.entries[0].title, "A again")
        history.recordVisit(url: URL(string: "https://b.example")!, title: "B", mode: .normal, at: t0.addingTimeInterval(10))
        XCTAssertEqual(history.entries.map(\.title), ["B", "A again"])
        XCTAssertEqual(history.search("a.exam").map(\.title), ["A again"])
    }

    func testForgetSiteIncludesSubdomains() {
        var history = History()
        for (i, u) in ["https://example.com", "https://mail.example.com/inbox", "https://other.org", "https://notexample.com"].enumerated() {
            history.recordVisit(url: URL(string: u)!, title: u, mode: .normal, at: t0.addingTimeInterval(Double(i)))
        }
        XCTAssertEqual(history.forgetSite("example.com"), 2)
        XCTAssertEqual(Set(history.entries.compactMap(\.url.host)), ["other.org", "notexample.com"])
    }

    func testClearSinceAndLimit() {
        var history = History(limit: 3)
        for i in 0..<5 {
            history.recordVisit(url: URL(string: "https://s\(i).example")!, title: "\(i)", mode: .normal, at: t0.addingTimeInterval(Double(i) * 60))
        }
        XCTAssertEqual(history.entries.map(\.title), ["4", "3", "2"])
        history.clear(since: t0.addingTimeInterval(180))
        XCTAssertEqual(history.entries.map(\.title), ["2"])
    }
}

final class SitePreferenceTests: XCTestCase {
    func testPerSitePreferences() {
        var store = SitePreferenceStore()
        let page = URL(string: "https://www.example.com/a")!
        let sub = URL(string: "https://docs.example.com")!
        store.update(for: page) { $0.darkMode = true; $0.zoom = 1.25 }
        XCTAssertTrue(store.darkMode(for: sub), "settings apply to the whole site")
        XCTAssertEqual(store.zoom(for: sub), 1.25)
        store.update(for: page) { $0.zoom = 9 }
        XCTAssertEqual(store.zoom(for: page), 3.0)
        store.update(for: page) { $0.blockingEnabled = false }
        XCTAssertEqual(store.blockingDisabledSites, ["example.com"])
        store.update(for: page) { $0.darkMode = nil; $0.zoom = 1.0; $0.blockingEnabled = true }
        XCTAssertTrue(store.sites.isEmpty, "defaults aren't stored")
        // Dark Page off for one site is a real choice (Dark pages everywhere).
        store.update(for: page) { $0.darkMode = false }
        XCTAssertEqual(store.preferences(for: page).darkMode, false)
        XCTAssertEqual(SitePreferenceStore.step(1.0, by: 1), 1.15)
        XCTAssertEqual(SitePreferenceStore.step(1.0, by: -1), 0.85)
        XCTAssertEqual(SitePreferenceStore.step(3.0, by: 1), 3.0)
    }

    func testJavaScriptPerSite() {
        var store = SitePreferenceStore()
        let page = URL(string: "https://news.example.org/story")!
        XCTAssertTrue(store.javaScriptEnabled(for: page), "on by default")
        store.update(for: page) { $0.javaScript = false }
        XCTAssertFalse(store.javaScriptEnabled(for: URL(string: "https://example.org")!))
        store.update(for: page) { $0.javaScript = true }
        XCTAssertTrue(store.sites.isEmpty, "turning it back on stores nothing")
    }
}

final class DownloadTests: XCTestCase {
    func testPrivateDownloadsAreNotListed() {
        var list = DownloadList()
        list.add(DownloadRecord(filename: "a.pdf", sourceURL: nil, startedAt: Date()), mode: .normal)
        list.add(DownloadRecord(filename: "secret.pdf", sourceURL: nil, startedAt: Date()), mode: .private)
        XCTAssertEqual(list.records.map(\.filename), ["a.pdf"])
        list.markInterrupted()
        XCTAssertEqual(list.records[0].state, .failed)
    }

    func testNaming() {
        XCTAssertEqual(DownloadNaming.sanitize("../../etc/passwd", fallbackURL: nil), "_.._etc_passwd")
        XCTAssertEqual(DownloadNaming.sanitize(nil, fallbackURL: URL(string: "https://x.example/files/report%20final.pdf")), "report final.pdf")
        XCTAssertEqual(DownloadNaming.sanitize("  ", fallbackURL: URL(string: "https://x.example/")), "download")
        XCTAssertEqual(DownloadNaming.unique("a.pdf", existing: ["a.pdf", "a (2).pdf"]), "a (3).pdf")
        XCTAssertEqual(DownloadNaming.unique("notes", existing: ["notes"]), "notes (2)")
    }
}

final class LinkPolicyTests: XCTestCase {
    func testExternalApps() {
        XCTAssertEqual(LinkPolicy.externalLink(scheme: "https", isMainFrame: true, userTapped: false, setting: .alwaysAsk), .loadInPage)
        XCTAssertEqual(LinkPolicy.externalLink(scheme: "mailto", isMainFrame: true, userTapped: true, setting: .alwaysAsk), .ask)
        XCTAssertEqual(LinkPolicy.externalLink(scheme: "mailto", isMainFrame: true, userTapped: true, setting: .openTappedLinks), .open)
        XCTAssertEqual(LinkPolicy.externalLink(scheme: "itms-apps", isMainFrame: true, userTapped: false, setting: .openTappedLinks), .ask)
        XCTAssertEqual(LinkPolicy.externalLink(scheme: "someapp", isMainFrame: false, userTapped: false, setting: .openTappedLinks), .block)
        XCTAssertEqual(LinkPolicy.externalLink(scheme: "javascript", isMainFrame: true, userTapped: true, setting: .openTappedLinks), .block)
    }

    func testPrivateTabsBlockExternalAppsRegardlessOfSettingsOrNavigationSource() {
        for setting in ExternalAppSetting.allCases {
            for userTapped in [true, false] {
                for mainFrame in [true, false] {
                    for scheme in ["youtube", "mailto", "tel", "itms-apps"] {
                        XCTAssertEqual(LinkPolicy.externalLink(scheme: scheme, isMainFrame: mainFrame,
                                                               userTapped: userTapped, setting: setting,
                                                               mode: .private), .block)
                    }
                    for scheme in ["https", "http", "about", "blob", "data"] {
                        XCTAssertEqual(LinkPolicy.externalLink(scheme: scheme, isMainFrame: mainFrame,
                                                               userTapped: userTapped, setting: setting,
                                                               mode: .private), .loadInPage)
                    }
                }
            }
        }
    }

    func testPrivateWebLinksSuppressAppHandoffButKeepAnchorHandling() {
        let source = URL(string: "https://news.example.com/story#top")!
        let other = URL(string: "https://videos.example.net/watch?id=1")!
        let anchor = URL(string: "https://news.example.com/story#more")!
        func shouldReplay(_ destination: URL, mode: BrowsingMode = .private,
                          frame: Bool = true, tapped: Bool = true, newWindow: Bool = false) -> Bool {
            LinkPolicy.shouldLoadPrivateLinkInWebView(from: source, to: destination, mode: mode,
                                                     isMainFrame: frame, userTapped: tapped,
                                                     opensNewWindow: newWindow)
        }
        XCTAssertTrue(shouldReplay(other))
        XCTAssertTrue(shouldReplay(other, newWindow: true))
        XCTAssertFalse(shouldReplay(anchor))
        XCTAssertTrue(shouldReplay(anchor, newWindow: true))
        XCTAssertFalse(shouldReplay(other, mode: .normal))
        XCTAssertFalse(shouldReplay(other, frame: false))
        XCTAssertFalse(shouldReplay(other, tapped: false), "The replacement load must not recurse")
    }

    func testPrivateScriptedWebLinkRequiresRecentTapAndDoesNotReplayItsOwnLoad() {
        let source = URL(string: "https://search.example.com/results")!
        let target = URL(string: "https://video.example.net/watch")!
        func replay(_ url: URL = target, mode: BrowsingMode = .private,
                    method: String = "GET", loaded: Bool = true, seconds: Double? = 0.3) -> Bool {
            LinkPolicy.shouldReplayPrivateScriptedLink(from: source, to: url, mode: mode,
                                                       method: method, pageFinishedLoading: loaded,
                                                       secondsSinceUserInteraction: seconds)
        }
        XCTAssertTrue(replay())
        XCTAssertFalse(replay(mode: .normal))
        XCTAssertFalse(replay(method: "POST"))
        XCTAssertFalse(replay(loaded: false))
        XCTAssertFalse(replay(seconds: nil))
        XCTAssertFalse(replay(seconds: 1.5))
        XCTAssertFalse(replay(source))
    }

    func testUnsolicitedRedirects() {
        let a = URL(string: "https://news.example.com/story")!
        let b = URL(string: "https://spam.example.net/win")!
        let c = URL(string: "https://www.example.com/next")!
        func check(_ to: URL, link: Bool = false, loaded: Bool = true, seconds: Double? = nil) -> Bool {
            LinkPolicy.isUnsolicitedRedirect(from: a, to: to, isMainFrame: true, isLinkActivation: link,
                                             isFormOrHistory: false, pageFinishedLoading: loaded,
                                             secondsSinceUserInteraction: seconds)
        }
        XCTAssertTrue(check(b))
        XCTAssertTrue(check(b, seconds: 30))
        XCTAssertFalse(check(b, seconds: 0.3), "recent tap")
        XCTAssertFalse(check(b, link: true))
        XCTAssertFalse(check(b, loaded: false), "redirects during the initial load are normal")
        XCTAssertFalse(check(c), "same site")
    }

    func testPrivateSignInExceptions() {
        var exceptions = PrivateSignInExceptions()
        let id = exceptions.add(for: URL(string: "https://mail.example.com"))!
        XCTAssertEqual(exceptions.storeID(for: URL(string: "https://example.com/login")), id)
        XCTAssertNil(exceptions.storeID(for: URL(string: "https://other.com")))
        XCTAssertNil(exceptions.add(for: URL(string: "about:blank")))
        XCTAssertEqual(exceptions.removeAll(), [id])
        XCTAssertTrue(exceptions.sites.isEmpty)
    }

    func testSettingsDecodeOldFiles() throws {
        let old = try JSONDecoder().decode(BrowserSettings.self, from: Data(#"{"launchBehavior":"openEssentials"}"#.utf8))
        XCTAssertEqual(old.launchBehavior, .openEssentials)
        XCTAssertEqual(old.externalApps, .alwaysAsk)
        XCTAssertTrue(old.contentBlocking)
        XCTAssertEqual(old.enabledFilterLists, FilterListCatalog.defaultEnabledIDs)
    }
}

final class FilterTests: XCTestCase {
    func parse(_ text: String) -> ParsedFilterList { FilterParser.parse(text) }

    func testNetworkParsing() throws {
        let list = parse("""
        [Adblock Plus 2.0]
        ! Title: Test List
        ||ads.example.com^
        ||cdn.example.org/ads/*.js$script,third-party
        @@||ads.example.com/allowed^$image
        /banner/*/ad_$image,domain=news.com|~sports.news.com
        @@||goodsite.com^$document
        ||tracker.net^$redirect=noopjs
        /ads[0-9]+/
        ad
        ||x.com^$~script
        """)
        XCTAssertEqual(list.title, "Test List")
        XCTAssertEqual(list.network.count, 6)
        XCTAssertEqual(list.unsupported, 3)

        let first = list.network[0]
        XCTAssertEqual(first.anchorHost, "ads.example.com")
        XCTAssertFalse(first.isException)

        let second = list.network[1]
        XCTAssertEqual(second.resourceTypes, [.script])
        XCTAssertEqual(second.thirdParty, true)

        XCTAssertTrue(list.network[2].isException)
        XCTAssertEqual(list.network[3].includeDomains, ["news.com"])
        XCTAssertEqual(list.network[3].excludeDomains, ["sports.news.com"])
        XCTAssertTrue(list.network[4].isPageAllowlist)
        XCTAssertEqual(list.network[4].anchorHost, "goodsite.com")
        XCTAssertFalse(list.network[5].resourceTypes.contains(.script))
    }

    func testRegexesMatchLikeAdblock() throws {
        let list = parse("""
        ||ads.example.com^
        |https://exact.example/path|
        /pixel.gif?
        ||cdn.example.org/ads/*.js
        """)
        let matcher = FilterMatcher(filters: list.network)
        func blocked(_ url: String, page: String = "site.test", type: FilterResourceType = .image) -> Bool {
            matcher.shouldBlock(URL(string: url)!, pageHost: page, type: type)
        }
        XCTAssertTrue(blocked("https://ads.example.com/x.png"))
        XCTAssertTrue(blocked("https://sub.ads.example.com:8443/x"))
        XCTAssertFalse(blocked("https://ads.example.com.evil.net/x"))
        XCTAssertFalse(blocked("https://notads.example.com/x"))
        XCTAssertTrue(blocked("https://exact.example/path"))
        XCTAssertFalse(blocked("https://exact.example/path/more"))
        XCTAssertTrue(blocked("https://t.example/pixel.gif?id=1"))
        XCTAssertTrue(blocked("https://cdn.example.org/ads/v2/loader.js"))
        XCTAssertFalse(blocked("https://cdn.example.org/static/app.js"))
    }

    func testMatcherOptionsAndExceptions() {
        let list = parse("""
        ||tracker.example^$third-party
        ||cdn.example^$script
        @@||cdn.example/ok.js$script
        ||banner.example^$domain=news.test
        @@||trusted.test^$document
        """)
        let matcher = FilterMatcher(filters: list.network)
        XCTAssertTrue(matcher.shouldBlock(URL(string: "https://tracker.example/t.js")!, pageHost: "news.test", type: .script))
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://tracker.example/t.js")!, pageHost: "www.tracker.example", type: .script), "first-party")
        XCTAssertTrue(matcher.shouldBlock(URL(string: "https://cdn.example/x.js")!, pageHost: "a.test", type: .script))
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://cdn.example/x.png")!, pageHost: "a.test", type: .image))
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://cdn.example/ok.js")!, pageHost: "a.test", type: .script), "exception")
        XCTAssertTrue(matcher.shouldBlock(URL(string: "https://banner.example/b.png")!, pageHost: "m.news.test", type: .image))
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://banner.example/b.png")!, pageHost: "other.test", type: .image))
        XCTAssertFalse(matcher.shouldBlock(URL(string: "https://tracker.example/t.js")!, pageHost: "trusted.test", type: .script), "allowlisted page")
    }

    func testCosmeticAndScriptletParsing() {
        let list = parse("""
        ##.ad-banner
        ##div[id^="google_ads"]
        example.com,~shop.example.com##.sidebar-ad
        news.test#@#.ad-banner
        ##.x:has-text(Sponsored)
        ##.broken[
        example.com##+js(set-constant, adsEnabled, false)
        example.com##+js(aopr, __ads)
        example.com#@#+js(aopr, __ads)
        example.com##+js(unknown-scriptlet)
        ##+js(set, generic, 1)
        example.com#?#.ad:-abp-has(.x)
        """)
        XCTAssertEqual(list.cosmetic.count, 4)
        XCTAssertEqual(list.scriptlets.count, 3)
        XCTAssertEqual(list.unsupported, 5)

        let invocations = ScriptletLibrary.invocations(for: "www.example.com", in: list.scriptlets)
        XCTAssertEqual(invocations, [.init(name: "set-constant", args: ["adsEnabled", "false"])])
        XCTAssertTrue(ScriptletLibrary.invocations(for: "other.com", in: list.scriptlets).isEmpty)
    }

    func testCompilerOutputIsValidWebKitJSON() throws {
        let list = parse("""
        ||ads.example.com^$third-party
        @@||ads.example.com/ok^
        @@||trusted.test^$document
        ##.ad-banner
        news.test#@#.ad-banner
        example.com##.sidebar-ad
        """)
        let output = ContentRuleCompiler.compile(list, disabledSites: ["mysite.test"])
        let chunks = try output.chunks.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]])
        }
        XCTAssertEqual(chunks.count, 3)
        for (index, rules) in chunks.enumerated() {
            let actions = rules.compactMap { ($0["action"] as? [String: Any])?["type"] as? String }
            XCTAssertEqual(actions.first, index == 0 ? "block" : "css-display-none")
            XCTAssertEqual(actions.last, "ignore-previous-rules")
            let trigger = rules.first?["trigger"] as? [String: Any]
            if index == 0 {
                XCTAssertEqual(trigger?["load-type"] as? [String], ["third-party"])
                XCTAssertFalse(actions.contains("css-display-none"))
            } else {
                XCTAssertFalse(actions.contains("block"))
            }
            if index == 1 {
                XCTAssertEqual(trigger?["unless-top-url"] as? [String], [ContentRuleCompiler.hostPattern("news.test")])
            }
            let lastTrigger = rules.last?["trigger"] as? [String: Any]
            XCTAssertEqual(lastTrigger?["if-top-url"] as? [String], [ContentRuleCompiler.hostPattern("mysite.test")])
            for rule in rules {
                let trigger = rule["trigger"] as? [String: Any]
                XCTAssertFalse(trigger?["if-top-url"] != nil && trigger?["unless-top-url"] != nil)
                if let filter = trigger?["url-filter"] as? String {
                    XCTAssertNoThrow(try NSRegularExpression(pattern: filter))
                }
            }
        }
    }

    func testChunkingRepeatsExceptionsInEveryChunk() throws {
        var text = "@@||ok.example/file.js|\n"
        for i in 0..<25 { text += "||ad\(i).example/file.js|\n" }
        let output = ContentRuleCompiler.compile(parse(text), chunkSize: 10)
        XCTAssertEqual(output.chunks.count, 3)
        for chunk in output.chunks {
            let rules = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(chunk.utf8)) as? [[String: Any]])
            XCTAssertLessThanOrEqual(rules.count, 10)
            XCTAssertEqual((rules.last?["action"] as? [String: Any])?["type"] as? String, "ignore-previous-rules")
        }
    }

    func testScriptletArgumentEscapes() {
        let list = parse(#"""
        example.com##+js(nostif, /ads\.js/, 100)
        example.com##+js(set, a\, b, 1)
        """#)
        XCTAssertEqual(list.scriptlets.map(\.args), [["/ads\\.js/", "100"], ["a, b", "1"]])
    }

    func testStarterRulesParse() {
        let list = parse(FilterListCatalog.starterRules)
        XCTAssertEqual(list.unsupported, 0)
        XCTAssertEqual(list.network.count, 30)
    }

    /// Parses real lists when POYOLU_FILTER_FIXTURES points at a folder of
    /// downloaded .txt lists. Skipped otherwise (lists aren't committed).
    func testRealListsIfAvailable() throws {
        guard let folder = ProcessInfo.processInfo.environment["POYOLU_FILTER_FIXTURES"] else {
            throw XCTSkip("Set POYOLU_FILTER_FIXTURES to run against real filter lists")
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".txt") }
        XCTAssertFalse(files.isEmpty)
        var combined = ParsedFilterList()
        for file in files.sorted() {
            let text = try String(contentsOfFile: folder + "/" + file, encoding: .utf8)
            let list = parse(text)
            print("\(file): \(list.network.count) network, \(list.cosmetic.count) cosmetic, \(list.scriptlets.count) scriptlets, \(list.unsupported) unsupported")
            combined.append(list)
        }
        var badRegex = 0
        for filter in combined.network where (try? NSRegularExpression(pattern: filter.urlRegex)) == nil {
            badRegex += 1
            if badRegex < 5 { print("bad regex: \(filter.raw) -> \(filter.urlRegex)") }
        }
        XCTAssertEqual(badRegex, 0)
        let started = Date()
        let output = ContentRuleCompiler.compile(combined)
        print("compiled \(output.ruleCount) rules into \(output.chunks.count) chunks in \(Date().timeIntervalSince(started))s")
        if let dump = ProcessInfo.processInfo.environment["POYOLU_FILTER_JSON_DUMP"] {
            let directory = URL(fileURLWithPath: dump, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (index, chunk) in output.chunks.enumerated() {
                try chunk.write(to: directory.appendingPathComponent("rules-\(index).json"), atomically: true, encoding: .utf8)
            }
        }
        let matcher = FilterMatcher(filters: combined.effectiveNetwork)
        let probe = Date()
        var hits = 0
        for i in 0..<500 {
            if matcher.shouldBlock(URL(string: "https://www.googletagmanager.com/gtm.js?id=\(i)")!, pageHost: "news.test", type: .script) { hits += 1 }
            _ = matcher.shouldBlock(URL(string: "https://news.test/static/app\(i).js")!, pageHost: "news.test", type: .script)
        }
        print("1000 matcher lookups in \(Date().timeIntervalSince(probe))s, \(hits) blocked")
    }
}


final class DesktopSiteRequestTests: XCTestCase {
    private let version = OperatingSystemVersion(majorVersion: 26, minorVersion: 2, patchVersion: 1)

    func testDesktopUserAgentIsScopedToRequestedSiteAndCanBeCleared() {
        let mobile = URL(string: "https://m.example.com/article")!
        let desktop = URL(string: "https://www.example.com/article")!
        let unrelated = URL(string: "https://other.example.org/article")!
        var store = SitePreferenceStore()
        store.update(for: mobile) { $0.desktopSite = true }

        for url in [mobile, desktop] {
            let agent = DesktopSiteRequest.userAgent(for: url, enabled: store.desktopSite(for: url), systemVersion: version)
            XCTAssertTrue(agent?.contains("Macintosh") == true)
            XCTAssertTrue(agent?.contains("Version/26.2") == true)
            XCTAssertFalse(agent?.contains("Mobile") == true)
            XCTAssertFalse(agent?.contains("iPhone") == true)
        }
        XCTAssertNil(DesktopSiteRequest.userAgent(for: unrelated, enabled: store.desktopSite(for: unrelated), systemVersion: version))
        store.update(for: desktop) { $0.desktopSite = false }
        XCTAssertNil(DesktopSiteRequest.userAgent(for: mobile, enabled: store.desktopSite(for: mobile), systemVersion: version))
    }

    func testDesktopUserAgentDoesNotApplyToInternalURLs() {
        for url in [nil, URL(string: "about:blank"), URL(string: "file:///tmp/page.html"), URL(string: "custom://example.com")] {
            XCTAssertNil(DesktopSiteRequest.userAgent(for: url, enabled: true, systemVersion: version))
        }
    }
}

final class ForcedDesktopLayoutTests: XCTestCase {
    func testModesAndBackwardCompatiblePersistence() throws {
        let legacy = try JSONDecoder().decode(SitePreferences.self, from: Data(#"{"desktopSite":true}"#.utf8))
        XCTAssertEqual(legacy.desktopLayout, .requested)
        XCTAssertEqual(SitePreferences().desktopLayout, .mobile)
        var store = SitePreferenceStore()
        let site = URL(string: "https://m.example.com")!
        let sibling = URL(string: "https://www.example.com/story")!
        let unrelated = URL(string: "https://other.example.org")!
        store.update(for: site) { $0.desktopLayout = $0.desktopLayout.togglingForce }
        let saved = try JSONEncoder().encode(store)
        store = try JSONDecoder().decode(SitePreferenceStore.self, from: saved)
        XCTAssertEqual(store.preferences(for: sibling).desktopLayout, .forced)
        XCTAssertTrue(store.desktopSite(for: site))
        XCTAssertEqual(store.preferences(for: unrelated).desktopLayout, .mobile)
        store.update(for: sibling) { $0.desktopLayout = $0.desktopLayout.togglingForce }
        XCTAssertEqual(store.preferences(for: site).desktopLayout, .requested)
        store.update(for: sibling) { $0.desktopLayout = .forced }
        store.update(for: sibling) { $0.desktopLayout = $0.desktopLayout.togglingDesktopRequest }
        XCTAssertTrue(store.sites.isEmpty)
    }
}

final class HiddenItemsPersistenceTests: XCTestCase {
    func testHiddenItemsSurviveReopeningAndUndoAndRestoreStaySiteScoped() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = StateStore(directory: directory)
        let file = "site-preferences.json"
        let current = URL(string: "https://www.example.com/article")!
        let other = URL(string: "https://example.org/article")!
        var preferences = SitePreferenceStore()
        preferences.update(for: current) { $0.hiddenSelectors = ["#banner", "#promo"]; $0.customCSS = "h1 { color: red }" }
        preferences.update(for: other) { $0.hiddenSelectors = ["#elsewhere"] }
        try state.save(preferences, to: file)

        var reopened = try XCTUnwrap(StateStore(directory: directory).load(SitePreferenceStore.self, from: file))
        XCTAssertEqual(reopened.preferences(for: current).hiddenSelectors, ["#banner", "#promo"])
        reopened.update(for: current) { $0.hiddenSelectors?.removeLast() }
        XCTAssertEqual(reopened.preferences(for: current).hiddenSelectors, ["#banner"])
        reopened.update(for: current) { $0.hiddenSelectors = [] }
        try state.save(reopened, to: file)

        let restored = try XCTUnwrap(StateStore(directory: directory).load(SitePreferenceStore.self, from: file))
        XCTAssertNil(restored.preferences(for: current).hiddenSelectors)
        XCTAssertEqual(restored.preferences(for: current).customCSS, "h1 { color: red }")
        XCTAssertEqual(restored.preferences(for: other).hiddenSelectors, ["#elsewhere"])
    }
}
