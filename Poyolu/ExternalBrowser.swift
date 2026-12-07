import Foundation
import UIKit

/// Browsers Poyolu can hand the current page to. Each one's URL scheme is
/// listed in LSApplicationQueriesSchemes so iOS lets Poyolu check it's installed.
enum ExternalBrowser: String, CaseIterable, Identifiable {
    case safari, firefox, chrome, edge, brave, duckDuckGo

    var id: String { rawValue }

    var name: String {
        switch self {
        case .safari: return "Safari"
        case .firefox: return "Firefox"
        case .chrome: return "Chrome"
        case .edge: return "Edge"
        case .brave: return "Brave"
        case .duckDuckGo: return "DuckDuckGo"
        }
    }

    func url(for page: URL) -> URL? {
        let full = page.absoluteString
        let encoded = full.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? full
        let secure = page.scheme?.lowercased() == "https"
        let rest = full.replacingOccurrences(of: #"^https?://"#, with: "", options: .regularExpression)
        switch self {
        case .safari: return URL(string: (secure ? "x-safari-https://" : "x-safari-http://") + rest)
        case .firefox: return URL(string: "firefox://open-url?url=\(encoded)")
        case .chrome: return URL(string: (secure ? "googlechromes://" : "googlechrome://") + rest)
        case .edge: return URL(string: (secure ? "microsoft-edge-https://" : "microsoft-edge-http://") + rest)
        case .brave: return URL(string: "brave://open-url?url=\(encoded)")
        case .duckDuckGo: return URL(string: "ddgQuickLink://\(full)")
        }
    }

    /// Browsers that are installed (Safari always is).
    @MainActor
    static func installed(for page: URL) -> [ExternalBrowser] {
        allCases.filter { browser in
            guard let url = browser.url(for: page) else { return false }
            return browser == .safari || UIApplication.shared.canOpenURL(url)
        }
    }
}
