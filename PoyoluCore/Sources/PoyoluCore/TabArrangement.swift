import Foundation

public enum OpenTabSort: String, CaseIterable, Sendable {
    case manual, title, website

    public var label: String {
        switch self {
        case .manual: "Manual"
        case .title: "Title"
        case .website: "Website"
        }
    }
}

public struct OpenTabGroup: Identifiable, Equatable, Sendable {
    /// The exact hostname, not a registrable-domain guess. nil = no group heading.
    public let host: String?
    public let tabs: [TabRecord]
    public var id: String { host ?? "" }
}

public enum TabArrangement {
    public static func arrange(_ tabs: [TabRecord], sort: OpenTabSort, groupByHost: Bool) -> [OpenTabGroup] {
        let ordered = sort == .manual ? tabs : tabs.enumerated().sorted { lhs, rhs in
            if sort == .website {
                let order = host(lhs.element).localizedStandardCompare(host(rhs.element))
                if order != .orderedSame { return order == .orderedAscending }
            }
            let order = lhs.element.displayTitle.localizedStandardCompare(rhs.element.displayTitle)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.offset < rhs.offset
        }.map(\.element)
        guard groupByHost else { return [OpenTabGroup(host: nil, tabs: ordered)] }
        var hosts: [String] = []
        var members: [String: [TabRecord]] = [:]
        for tab in ordered {
            let key = host(tab)
            if members[key] == nil { hosts.append(key) }
            members[key, default: []].append(tab)
        }
        return hosts.map { OpenTabGroup(host: $0, tabs: members[$0, default: []]) }
    }

    private static func host(_ tab: TabRecord) -> String {
        tab.url?.host?.lowercased() ?? "Other pages"
    }
}
