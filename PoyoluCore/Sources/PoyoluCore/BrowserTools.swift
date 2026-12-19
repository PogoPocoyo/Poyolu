import Foundation

public enum PasteIntent: Equatable {
    case link(URL), tracking(String), search(String)

    public static func classify(_ input: String) -> Self? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let code = text.uppercased()
        if code.range(of: #"^(1Z[A-Z0-9]{16}|[A-Z]{2}[0-9]{9}[A-Z]{2}|[0-9]{12,22})$"#,
                      options: .regularExpression) != nil { return .tracking(text) }
        if case .url(let url) = AddressResolver.resolve(text, engine: .duckDuckGo),
           AddressResolver.isStorableWebURL(url) { return .link(url) }
        return .search(text)
    }
}

/// Unwrap only known routes. An arbitrary next= parameter may be part of a login.
public enum LinkPreview {
    public static func valid(_ url: URL) -> Bool {
        AddressResolver.isStorableWebURL(url) && url.user == nil && url.password == nil
    }

    public static func shortener(_ url: URL) -> Bool {
        valid(url) && url.scheme?.lowercased() == "https" && url.port == nil &&
        ["bit.ly", "t.co", "tinyurl.com", "youtu.be", "aka.ms", "is.gd"].contains(url.host?.lowercased() ?? "")
    }

    public static func chain(_ first: URL) -> [URL] {
        guard valid(first) else { return [] }
        var links = [first]
        while links.count < 6, let current = links.last,
              let parts = URLComponents(url: current, resolvingAgainstBaseURL: false) {
            let keys: [String]
            switch (parts.host?.lowercased() ?? "", parts.path) {
            case ("www.google.com", "/url"), ("google.com", "/url"),
                 ("www.google.com.au", "/url"): keys = ["url", "q"]
            case ("l.facebook.com", "/l.php"), ("lm.facebook.com", "/l.php"),
                 ("l.instagram.com", "/"): keys = ["u"]
            case ("duckduckgo.com", "/l/"), ("www.duckduckgo.com", "/l/"): keys = ["uddg"]
            case ("www.youtube.com", "/redirect"), ("youtube.com", "/redirect"): keys = ["q"]
            case ("out.reddit.com", "/"): keys = ["url"]
            default: return links
            }
            let targets = (parts.queryItems ?? []).filter { keys.contains($0.name) }
            guard targets.count == 1, let raw = targets.first?.value,
                  let next = AddressResolver.explicitURL(raw), valid(next), !links.contains(next) else { break }
            links.append(next)
        }
        return links
    }
}

public struct NamedSession: Codable, Identifiable {
    public let id: UUID
    public let name: String
    public let date: Date
    public let profile: UUID?
    public let snapshot: SessionSnapshot
    public let spaces: [UUID: UUID]

    public init?(name: String, store: TabStore, profile: UUID?, assignments: [UUID: UUID]) {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let tabs = store.tabs(in: .normal).filter { $0.profileID == profile }
        guard !label.isEmpty, !tabs.isEmpty, store.selected?.isPrivate != true else { return nil }
        id = UUID()
        self.name = String(label.prefix(80))
        date = Date()
        self.profile = profile
        snapshot = SessionSnapshot(capturing: TabStore(tabs: tabs, selectedID: store.selectedID))
        let ids = Set(tabs.map(\.id))
        spaces = assignments.filter { ids.contains($0.key) }
    }

    /// Append without replacing live pages. New IDs keep repeated restores independent.
    public func append(to store: inout TabStore, profile owner: UUID?) -> [UUID: UUID] {
        guard owner == profile, store.selected?.isPrivate != true,
              snapshot.version == SessionSnapshot.currentVersion,
              snapshot.tabs.allSatisfy({ $0.profileID == owner }) else { return [:] }
        var mapping = [UUID: UUID]()
        var selected: UUID?
        var pages: [TabRecord] = []
        for page in snapshot.tabs {
            let url = page.url.flatMap { LinkPreview.valid($0) ? $0 : nil }
            let tab = TabRecord(url: url, title: url == nil ? "" : page.title,
                                mode: .normal, profileID: owner)
            pages.append(tab)
            mapping[tab.id] = spaces[page.id]
            if page.id == snapshot.selectedTabID { selected = tab.id }
        }
        store.appendNormalPages(pages, selected: selected ?? pages.first?.id)
        return mapping
    }
}
