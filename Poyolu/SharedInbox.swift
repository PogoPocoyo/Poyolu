import Foundation

/// Links sent to Poyolu from the share sheet. The Share extension appends
/// them to a list in the shared App Group; the app opens them as tabs the
/// next time it becomes active.
enum SharedInbox {
    static let appGroup = "group.com.pogopocoyo.Poyolu"
    static let key = "pendingSharedURLs"

    static var defaults: UserDefaults? { UserDefaults(suiteName: appGroup) }

    static func add(_ url: URL) -> Bool {
        guard let defaults else { return false }
        var pending = defaults.stringArray(forKey: key) ?? []
        pending.append(url.absoluteString)
        defaults.set(Array(pending.suffix(50)), forKey: key)
        return true
    }

    static func takeAll() -> [URL] {
        guard let defaults else { return [] }
        let pending = defaults.stringArray(forKey: key) ?? []
        defaults.removeObject(forKey: key)
        return pending.compactMap { string in
            guard let url = URL(string: string), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return url
        }
    }
}
