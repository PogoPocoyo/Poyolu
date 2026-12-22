import Foundation

public enum DesktopLayout: Equatable, Sendable {
    case mobile, requested, forced

    public var togglingDesktopRequest: Self { self == .mobile ? .requested : .mobile }
    public var togglingForce: Self { self == .forced ? .requested : .forced }
}

/// Per-site choices. Nil means "use the default".
public struct SitePreferences: Codable, Equatable, Sendable {
    public var darkMode: Bool?
    public var desktopSite: Bool?
    public var forceDesktopLayout: Bool?

    public var desktopLayout: DesktopLayout {
        get {
            if forceDesktopLayout == true { return .forced }
            return desktopSite == true ? .requested : .mobile
        }
        set {
            desktopSite = newValue == .mobile ? nil : true
            forceDesktopLayout = newValue == .forced ? true : nil
        }
    }
    public var zoom: Double?
    public var blockingEnabled: Bool?
    public var pageFilteringDisabled: Bool?
    public var bannerDismissalDisabled: Bool?
    public var linkCleaningDisabled: Bool?
    public var denyCamera: Bool?
    public var denyMicrophone: Bool?
    public var denyLocation: Bool?

    public var hasShieldOverrides: Bool {
        blockingEnabled != nil || pageFilteringDisabled != nil || bannerDismissalDisabled != nil ||
        linkCleaningDisabled != nil || javaScript != nil || denyCamera != nil ||
        denyMicrophone != nil || denyLocation != nil
    }

    public mutating func resetShields() {
        blockingEnabled = nil
        pageFilteringDisabled = nil
        bannerDismissalDisabled = nil
        linkCleaningDisabled = nil
        javaScript = nil
        denyCamera = nil
        denyMicrophone = nil
        denyLocation = nil
    }
    /// False turns JavaScript off for the site.
    public var javaScript: Bool?
    /// The user's own CSS for the site, added to every page of it.
    public var customCSS: String?
    /// Page parts hidden with Hide Distracting Items (CSS selectors).
    public var hiddenSelectors: [String]?

    public init(darkMode: Bool? = nil, desktopSite: Bool? = nil, zoom: Double? = nil, blockingEnabled: Bool? = nil,
                javaScript: Bool? = nil, customCSS: String? = nil, hiddenSelectors: [String]? = nil, forceDesktopLayout: Bool? = nil) {
        self.darkMode = darkMode
        self.desktopSite = desktopSite
        self.forceDesktopLayout = forceDesktopLayout
        self.zoom = zoom
        self.blockingEnabled = blockingEnabled
        self.javaScript = javaScript
        self.customCSS = customCSS
        self.hiddenSelectors = hiddenSelectors
    }

    public var isEmpty: Bool {
        darkMode == nil && desktopSite == nil && forceDesktopLayout == nil && zoom == nil && !hasShieldOverrides && customCSS == nil && hiddenSelectors == nil
    }
}

/// Per-site preferences keyed by site (see `SiteKey`).
public struct SitePreferenceStore: Codable, Equatable, Sendable {
    public static let zoomSteps: [Double] = [0.5, 0.67, 0.75, 0.85, 1.0, 1.15, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]

    public private(set) var sites: [String: SitePreferences]

    public init(sites: [String: SitePreferences] = [:]) {
        self.sites = sites
    }

    public func preferences(for url: URL?) -> SitePreferences {
        guard let site = SiteKey.site(for: url) else { return SitePreferences() }
        return sites[site] ?? SitePreferences()
    }

    public func darkMode(for url: URL?) -> Bool { preferences(for: url).darkMode ?? false }
    public func desktopSite(for url: URL?) -> Bool { preferences(for: url).desktopLayout != .mobile }
    public func zoom(for url: URL?) -> Double { preferences(for: url).zoom ?? 1.0 }
    public func blockingEnabled(for url: URL?) -> Bool { preferences(for: url).blockingEnabled ?? true }
    public func javaScriptEnabled(for url: URL?) -> Bool { preferences(for: url).javaScript ?? true }

    public var shieldExceptions: [String] {
        sites.filter { $0.value.hasShieldOverrides }.map(\.key).sorted()
    }

    /// Sites where the user turned blocking off.
    public var blockingDisabledSites: [String] {
        sites.filter { $0.value.blockingEnabled == false }.map(\.key).sorted()
    }

    public mutating func update(for url: URL?, javaScriptDefault: Bool = true, _ change: (inout SitePreferences) -> Void) {
        guard let site = SiteKey.site(for: url) else { return }
        var prefs = sites[site] ?? SitePreferences()
        change(&prefs)
        if let zoom = prefs.zoom {
            let clamped = min(max(zoom, Self.zoomSteps.first!), Self.zoomSteps.last!)
            prefs.zoom = abs(clamped - 1.0) < 0.001 ? nil : clamped
        }
        if let css = prefs.customCSS, css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { prefs.customCSS = nil }
        if prefs.hiddenSelectors?.isEmpty == true { prefs.hiddenSelectors = nil }
        if prefs.desktopSite == false { prefs.desktopSite = nil }
        if prefs.forceDesktopLayout == false { prefs.forceDesktopLayout = nil }
        if prefs.blockingEnabled == true { prefs.blockingEnabled = nil }
        if prefs.javaScript == javaScriptDefault { prefs.javaScript = nil }
        sites[site] = prefs.isEmpty ? nil : prefs
    }

    public mutating func forgetSite(_ site: String) {
        sites = sites.filter { !SiteKey.host($0.key, belongsTo: site) }
    }

    /// The next zoom step up (+1) or down (-1) from `current`.
    public static func step(_ current: Double, by direction: Int) -> Double {
        if direction > 0 {
            return zoomSteps.first { $0 > current + 0.001 } ?? zoomSteps.last!
        } else {
            return zoomSteps.last { $0 < current - 0.001 } ?? zoomSteps.first!
        }
    }
}


/// The explicit request identity is separate from WebKit's rendering mode.
/// Do not guess a different hostname or rewrite the user's URL.
public enum DesktopSiteRequest {
    public static func userAgent(for url: URL?, enabled: Bool, systemVersion: OperatingSystemVersion) -> String? {
        guard enabled, let url, let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host?.isEmpty == false else { return nil }
        let safariVersion = "\(systemVersion.majorVersion).\(systemVersion.minorVersion)"
        return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safariVersion) Safari/605.1.15"
    }
}
