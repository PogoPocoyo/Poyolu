import Foundation

/// A profile is a WebKit cookie and site-data container, not a separate
/// Poyolu library. The built-in profile always points to the original store.
public struct SignInProfiles: Codable, Equatable, Sendable {
    public struct Profile: Identifiable, Codable, Equatable, Sendable {
        public let id: UUID?
        public fileprivate(set) var name: String
        public fileprivate(set) var autoClear: Set<String> = []
    }

    public private(set) var all = [Profile(id: nil, name: "Default")]
    public private(set) var preferredID: UUID?
    public var hasAdditionalProfiles: Bool { all.count > 1 }
    public init() {}

    public func label(for id: UUID?) -> String {
        all.first { $0.id == id }?.name ?? "Other profile"
    }

    public func canName(_ proposed: String, excluding index: Int? = nil) -> Bool {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...32).contains(name.count)
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
            && !all.indices.contains { $0 != index && all[$0].name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    @discardableResult
    public mutating func add(_ proposed: String) -> UUID? {
        guard canName(proposed) else { return nil }
        let id = UUID()
        all.append(Profile(id: id, name: proposed.trimmingCharacters(in: .whitespacesAndNewlines)))
        return id
    }

    public mutating func rename(_ id: UUID, to proposed: String) {
        guard let index = all.firstIndex(where: { $0.id == id }), canName(proposed, excluding: index) else { return }
        all[index].name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public mutating func prefer(_ id: UUID?) {
        guard all.contains(where: { $0.id == id }) else { return }
        preferredID = id
    }

    /// The picker supplies actual WKWebsiteDataRecord display names. Do not
    /// guess a registrable domain from a user string or match substrings.
    public mutating func setAutoClear(_ site: String, enabled: Bool, in id: UUID?) {
        let key = SiteKey.normalizedHost(site)
        guard !key.isEmpty, let index = all.firstIndex(where: { $0.id == id }) else { return }
        if enabled { all[index].autoClear.insert(key) }
        else { all[index].autoClear.remove(key) }
    }

    public func mayClear(record: String, in id: UUID?, tabs: [TabRecord], extraHosts: [String]) -> Bool {
        let site = SiteKey.normalizedHost(record)
        guard !site.isEmpty, all.first(where: { $0.id == id })?.autoClear.contains(site) == true else { return false }
        let hosts = tabs.compactMap { tab in
            tab.mode == .normal && tab.profileID == id ? tab.url?.host : nil
        }
        return !(hosts + extraHosts).contains { SiteKey.host($0, belongsTo: site) }
    }
}
