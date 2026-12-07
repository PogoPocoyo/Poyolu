import Foundation

/// Whether this signed build can use passkeys in web pages.
///
/// iOS lets a WKWebView browser use passkeys for any website only when the
/// app is signed with Apple's "Web Browser Public Key Credential"
/// entitlement, which Apple grants to approved browsers. Sideloading can't
/// add it. Poyolu reads the entitlements from the provisioning profile the
/// build was signed with and says what it finds; it doesn't pretend.
enum PasskeySupport {
    static let entitlement = "com.apple.developer.web-browser.public-key-credential"

    enum State: Equatable {
        case available
        case unavailable
        /// No embedded profile to read (for example an App Store build).
        case unknown
    }

    static let state: State = {
        guard let entitlements = profileEntitlements() else { return .unknown }
        return (entitlements[entitlement] as? Bool) == true ? .available : .unavailable
    }()

    static var isAvailable: Bool { state != .unavailable }

    private static func profileEntitlements() -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        // The profile is a signed container with a plain XML plist inside.
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return nil }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else { return nil }
        return plist["Entitlements"] as? [String: Any]
    }
}
