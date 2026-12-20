import Foundation

public enum ProtectionMode: String, Codable, Sendable, CaseIterable {
    case standard, advanced, aggressive, custom

    public var lists: [String]? {
        switch self {
        case .standard: return ["easylist", "easyprivacy", "ubo-badware"]
        case .advanced: return FilterListCatalog.defaultEnabledIDs
        case .aggressive: return FilterListCatalog.all.map(\.id)
        case .custom: return nil
        }
    }
    public var summary: String {
        switch self {
        case .standard: return "Native ad, tracker and harmful site filters."
        case .advanced: return "Adds mobile ads, annoyances, video filters and site-specific scripts."
        case .aggressive: return "All built-in lists, including social widgets. Some pages may break."
        case .custom: return "Choose individual lists and page protections."
        }
    }
}

extension BrowserSettings {
    public mutating func selectProtection(_ choice: ProtectionMode) {
        protectionMode = choice
        if let lists = choice.lists {
            enabledFilterLists = lists
            pageFiltering = choice != .standard
        }
    }
}

public struct FilterSubscription: Codable, Sendable, Equatable, Identifiable {
    public let key: UUID
    public let url: URL
    public var id: String { "custom-" + key.uuidString }
    public var info: FilterListInfo {
        FilterListInfo(id: id, name: url.host ?? "Custom list", summary: url.lastPathComponent, url: url)
    }
    public init?(_ input: String) {
        guard input.utf8.count <= 2048,
              let link = URL(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              link.scheme?.lowercased() == "https", let host = link.host, !host.isEmpty,
              link.user == nil, link.password == nil, link.fragment == nil else { return nil }
        url = link
        key = UUID()
    }
}

public enum ProtectionRules {
    // The same parser and exception paths handle local rules and subscriptions.
    public static let supplemental = """
    youtube.com,youtube-nocookie.com##+js(poyolu-video)
    youtube.com##ytd-ad-slot-renderer
    youtube.com##ytm-promoted-sparkles-web-renderer
    youtube.com##ytm-ad-slot-renderer
    youtube.com##ytd-promoted-sparkles-web-renderer
    youtube.com##.ytp-ad-overlay-container
    youtube.com##.ytp-ad-image-overlay
    ||youtube.com/api/stats/ads
    ||youtube.com/pagead/
    ||youtube.com/ptracking
    ||youtube.com/get_midroll_info
    ||googlesyndication.com/pagead/js/adsbygoogle.js$script,third-party
    ||popads.net^$popup
    ||popcash.net^$popup
    ||adsterra.com^$popup,third-party
    ||doubleclick.net^$popup
    ||ads-twitter.com^$ping
    ||bat.bing.com/action/0$third-party
    ##ins.adsbygoogle
    ##iframe[src*="doubleclick.net/pagead/"]
    ##div[id^="div-gpt-ad-"]
    """
}
