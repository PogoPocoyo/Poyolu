import Foundation

/// How Poyolu treats links that would open another app (mailto:, tel:,
/// App Store, other apps' schemes).
public enum ExternalAppSetting: String, Codable, CaseIterable, Sendable {
    /// Always ask before leaving Poyolu (default).
    case alwaysAsk
    /// Links the user tapped open directly; anything a page triggers on its own still asks.
    case openTappedLinks

    public var displayName: String {
        switch self {
        case .alwaysAsk: return "Always Ask"
        case .openTappedLinks: return "Open Tapped Links Directly"
        }
    }
}

public enum ExternalLinkDecision: Equatable, Sendable {
    case loadInPage
    case ask
    case open
    case block
}

public enum LinkPolicy {
    /// Schemes WebKit handles inside the page.
    public static let inPageSchemes: Set<String> = ["http", "https", "about", "blob", "data"]

    public static func externalLink(scheme rawScheme: String?, isMainFrame: Bool, userTapped: Bool,
                                    setting: ExternalAppSetting, mode: BrowsingMode = .normal) -> ExternalLinkDecision {
        guard let scheme = rawScheme?.lowercased() else { return .loadInPage }
        if inPageSchemes.contains(scheme) { return .loadInPage }
        if mode == .private || scheme == "javascript" || scheme == "file" { return .block }
        // Frames (often ads) never get to launch apps, and neither does a page
        // that wasn't tapped unless the user is asked first.
        if !isMainFrame && !userTapped { return .block }
        if userTapped && setting == .openTappedLinks { return .open }
        return .ask
    }

    /// Replay tapped Private web links through WKWebView.load so WebKit
    /// loads the site instead of trying to open an associated iOS app.
    public static func shouldLoadPrivateLinkInWebView(from source: URL?, to destination: URL,
                                                      mode: BrowsingMode, isMainFrame: Bool,
                                                      userTapped: Bool, opensNewWindow: Bool) -> Bool {
        guard mode == .private, isMainFrame, userTapped,
              let scheme = destination.scheme?.lowercased(), scheme == "https" || scheme == "http"
        else { return false }

        // Leave same-document anchors to WebKit so scrolling and history work
        // without a network reload. A new-window link isn't same-document.
        if !opensNewWindow, let source,
           var target = URLComponents(url: destination, resolvingAgainstBaseURL: true),
           var current = URLComponents(url: source, resolvingAgainstBaseURL: true),
           target.fragment != nil {
            target.fragment = nil
            current.fragment = nil
            if target == current { return false }
        }
        return true
    }

    /// Some links use a click handler that starts a GET instead of letting
    /// the anchor navigate. WebKit reports those as .other, not .linkActivated.
    public static func shouldReplayPrivateScriptedLink(from source: URL?, to destination: URL,
                                                       mode: BrowsingMode, method: String?,
                                                       pageFinishedLoading: Bool,
                                                       secondsSinceUserInteraction: Double?) -> Bool {
        guard pageFinishedLoading, let source, let origin = SiteKey.site(for: source),
              let target = SiteKey.site(for: destination), origin != target,
              (method ?? "GET").uppercased() == "GET",
              let seconds = secondsSinceUserInteraction, seconds >= 0, seconds < 1.5 else { return false }

        return shouldLoadPrivateLinkInWebView(from: source, to: destination, mode: mode,
                                              isMainFrame: true, userTapped: true, opensNewWindow: false)
    }

    /// Whether a main-frame navigation looks like an unsolicited redirect:
    /// a script or meta-refresh sending an already loaded page to another
    /// site without the user interacting recently.
    ///
    /// - Parameters:
    ///   - pageFinishedLoading: the current page had finished its initial load.
    ///   - secondsSinceUserInteraction: time since the last tap/key press in the page, if any.
    public static func isUnsolicitedRedirect(from source: URL?, to destination: URL?, isMainFrame: Bool,
                                             isLinkActivation: Bool, isFormOrHistory: Bool,
                                             pageFinishedLoading: Bool,
                                             secondsSinceUserInteraction: Double?) -> Bool {
        guard isMainFrame, !isLinkActivation, !isFormOrHistory, pageFinishedLoading,
              let sourceSite = SiteKey.site(for: source),
              let destinationSite = SiteKey.site(for: destination)
        else { return false }
        if sourceSite == destinationSite { return false }
        if let seconds = secondsSinceUserInteraction, seconds < 1.5 { return false }
        return true
    }
}

/// Private-mode "Stay Signed In" exceptions: sites whose Private tabs use a
/// dedicated, persistent, on-device WebKit store instead of a throwaway one.
/// Each site gets its own store, isolated from normal browsing and from
/// other sites.
public struct PrivateSignInExceptions: Codable, Equatable, Sendable {
    public private(set) var storeIDs: [String: UUID]

    public init(storeIDs: [String: UUID] = [:]) {
        self.storeIDs = storeIDs
    }

    public var sites: [String] { storeIDs.keys.sorted() }

    public func storeID(for url: URL?) -> UUID? {
        guard let site = SiteKey.site(for: url) else { return nil }
        return storeIDs[site]
    }

    @discardableResult
    public mutating func add(for url: URL?) -> UUID? {
        guard AddressResolver.isStorableWebURL(url), let site = SiteKey.site(for: url) else { return nil }
        if let existing = storeIDs[site] { return existing }
        let id = UUID()
        storeIDs[site] = id
        return id
    }

    /// Removes a site's exception and returns its store ID so the caller can delete the store.
    @discardableResult
    public mutating func remove(site: String) -> UUID? {
        storeIDs.removeValue(forKey: site)
    }

    /// Removes every exception and returns all store IDs to delete.
    public mutating func removeAll() -> [UUID] {
        defer { storeIDs.removeAll() }
        return Array(storeIDs.values)
    }
}
