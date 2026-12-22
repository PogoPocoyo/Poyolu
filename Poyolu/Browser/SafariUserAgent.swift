import Foundation

/// The end of Mobile Safari's user agent, for this iOS version. Web views
/// say only "Mobile/15E148", which sites and firewalls read as an in-app
/// browser or a bot.
enum SafariUserAgent {
    static let applicationName: String = {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let minor = ProcessInfo.processInfo.operatingSystemVersion.minorVersion
        return "Version/\(major).\(minor) Mobile/15E148 Safari/604.1"
    }()
}
