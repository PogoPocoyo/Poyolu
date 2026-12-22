import Foundation

extension TabStore {
    /// A blank start page can remain after the last Private card closes.
    public var hasPrivatePages: Bool {
        tabs.contains { $0.isPrivate && $0.url != nil }
    }
}

/// Owned by one browser. Only the shared, transient store is retained here.
/// The caller supplies WebKit's nonpersistent factory and clears the retired
/// store after detaching it, so a new session never waits for asynchronous I/O.
public struct PrivateSession<Store: AnyObject> {
    private var shared: Store?

    public init() {}

    public mutating func store(sharing: Bool, make: () -> Store) -> Store {
        guard sharing else { return make() }
        if let shared { return shared }
        let store = make()
        shared = store
        return store
    }

    public mutating func retire() -> Store? {
        defer { shared = nil }
        return shared
    }
}

extension BrowserSettings {
    /// Session sharing always takes precedence over persistent exceptions.
    public func privateStoreID(for url: URL?, exceptions: PrivateSignInExceptions) -> UUID? {
        sharePrivateWebsiteData ? nil : exceptions.storeID(for: url)
    }
}
