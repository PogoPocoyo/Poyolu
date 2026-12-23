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
        if sort == .manual && !groupByHost {
            return [OpenTabGroup(host: nil, tabs: tabs)]
        }

        // Index by position so even identical records retain their input order.
        let hosts = sort == .website || groupByHost ? tabs.map(host) : []
        let order: [Int]
        if sort == .manual {
            order = Array(tabs.indices)
        } else {
            let titles = tabs.map(\.displayTitle)
            order = tabs.indices.sorted { lhs, rhs in
                if sort == .website {
                    let comparison = hosts[lhs].localizedStandardCompare(hosts[rhs])
                    if comparison != .orderedSame { return comparison == .orderedAscending }
                }
                let comparison = titles[lhs].localizedStandardCompare(titles[rhs])
                return comparison == .orderedSame ? lhs < rhs : comparison == .orderedAscending
            }
        }

        guard groupByHost else {
            return [OpenTabGroup(host: nil, tabs: order.map { tabs[$0] })]
        }
        var groupOrder: [String] = []
        var members: [String: [TabRecord]] = [:]
        for index in order {
            let key = hosts[index]
            if members[key] == nil { groupOrder.append(key) }
            members[key, default: []].append(tabs[index])
        }
        return groupOrder.map { OpenTabGroup(host: $0, tabs: members[$0, default: []]) }
    }

    private static func host(_ tab: TabRecord) -> String {
        tab.url?.host?.lowercased() ?? "Other pages"
    }
}
