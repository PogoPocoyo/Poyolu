import Foundation

/// Features controlled by a protection level. Device permissions and reports
/// are independent choices and survive preset changes.
public struct ShieldSettings: Codable, Equatable, Sendable {
    public var cleanLinks = true
    public var dismissBanners = true
    public var httpsOnly = false
    public var stopPopups = true
    public var video = true
    public var cosmetic = true
    public var estimates = true
    public var denyCamera = false
    public var denyMicrophone = false
    public var denyLocation = false
    public var disableJavaScript = false

    public init() {}

    mutating func apply(_ level: ProtectionMode) {
        guard level != .custom else { return }
        cleanLinks = true
        dismissBanners = level != .standard
        httpsOnly = level == .aggressive
        stopPopups = true
        video = level != .standard
        cosmetic = true
    }
}

public struct ShieldPolicy: Equatable, Sendable {
    public let enabled: Bool
    public let scripts: Bool
    public let banners: Bool
    public let popups: Bool
    public let cleanLinks: Bool
    public let estimates: Bool
    public let javaScript: Bool
    public let denyCamera: Bool
    public let denyMicrophone: Bool
    public let denyLocation: Bool

    public init(_ settings: BrowserSettings, site: SitePreferences) {
        let options = settings.shields
        enabled = settings.contentBlocking && site.blockingEnabled != false
        scripts = enabled && settings.pageFiltering && site.pageFilteringDisabled != true
        banners = enabled && options.dismissBanners && site.bannerDismissalDisabled != true
        popups = enabled && options.stopPopups
        cleanLinks = enabled && options.cleanLinks && site.linkCleaningDisabled != true
        estimates = enabled && options.estimates
        javaScript = site.javaScript ?? !options.disableJavaScript
        denyCamera = options.denyCamera || site.denyCamera == true
        denyMicrophone = options.denyMicrophone || site.denyMicrophone == true
        denyLocation = options.denyLocation || site.denyLocation == true
    }
}

extension BrowserSettings {
    mutating func migrateFilterPresets() {
        let ids = Set(enabledFilterLists)
        if protectionMode == .advanced, ids == Set(FilterListCatalog.previousAdvanced) {
            enabledFilterLists = FilterListCatalog.defaultEnabledIDs
        } else if protectionMode == .aggressive, ids == Set(FilterListCatalog.all.map(\.id)) {
            enabledFilterLists = ProtectionMode.aggressive.lists ?? enabledFilterLists
        } else if let expected = protectionMode.lists, Set(expected) != ids {
            protectionMode = .custom
        }
        shields.apply(protectionMode)
        if protectionMode == .custom { shields.video = ids.contains("ubo-quick") }
    }

    /// Read the old split preferences once. Never broaden a custom selection.
    public mutating func migrateShields(cleanLinks: Bool?, banners: Bool?, httpsOnly: Bool?, manual: Bool) {
        guard !migratedShields else { return }
        let baseline = shields
        if let cleanLinks { shields.cleanLinks = cleanLinks }
        if let banners, protectionMode != .standard { shields.dismissBanners = banners }
        if let httpsOnly { shields.httpsOnly = httpsOnly }
        if manual || baseline != shields || externalApps != .alwaysAsk ||
            pageFiltering != (protectionMode != .standard) { protectionMode = .custom }
        migratedShields = true
    }

    public mutating func setFilter(_ id: String, enabled: Bool) {
        protectionMode = .custom
        enabledFilterLists.removeAll { $0 == id }
        if enabled {
            if id == "ag-cookies" { enabledFilterLists.removeAll { $0 == "easylist-cookie" } }
            if id == "easylist-cookie" { enabledFilterLists.removeAll { $0 == "ag-cookies" } }
            enabledFilterLists.append(id)
        }
    }
}

/// Compilation inputs are distinct from download IDs. Only changes to these
/// features require rebuilding WebKit lists.
public struct ShieldRules: Equatable, Sendable {
    public var video: Bool
    public var cosmetic: Bool
    public var popups: Bool
    public init(_ settings: BrowserSettings) {
        video = settings.shields.video
        cosmetic = settings.shields.cosmetic
        popups = settings.shields.stopPopups
    }
    public var fingerprint: String { "\(video)-\(cosmetic)-\(popups)" }
    public func apply(to list: inout ParsedFilterList, ids: [String]) {
        if ids.contains("ubo-quick") { list.append(FilterParser.parse(ProtectionRules.extras)) }
        if video { list.append(FilterParser.parse(ProtectionRules.video)) }
        if !cosmetic {
            list.cosmetic.removeAll()
            list.scriptlets.removeAll { $0.name == "poyolu-text" }
        }
        if !popups {
            list.network.removeAll { $0.resourceTypes == [.popup] }
            for index in list.network.indices where list.network[index].resourceTypes.contains(.popup) {
                list.network[index].resourceTypes.remove(.popup)
            }
            list.scriptlets.removeAll { $0.name == "no-window-open-if" }
        }
    }
}
