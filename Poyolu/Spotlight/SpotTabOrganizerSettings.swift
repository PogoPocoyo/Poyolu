import PoyoluCore
import SwiftUI

enum TabOverviewLayout: String, CaseIterable {
    case grid = "Grid", list = "List"
    static let key = "spotlight.tabs.layout"
}

enum TabOverviewSize: String, CaseIterable {
    case compact = "Compact", standard = "Standard", large = "Large"
    static let key = "spotlight.tabs.size"

    var gridColumns: Int {
        switch self {
        case .compact: 3
        case .standard: 2
        case .large: 1
        }
    }

    var listRowHeight: CGFloat {
        switch self {
        case .compact: 56
        case .standard: 72
        case .large: 96
        }
    }
}

enum TabOverviewArrangement {
    static let sortKey = "spotlight.tabs.sort"
    static let islandsKey = "spotlight.tabs.showIslands"
    static let groupKey = "spotlight.tabs.groupByWebsite"
}

struct SpotTabOrganizerSettings: View {
    @AppStorage(TabOverviewLayout.key) private var layout: TabOverviewLayout = .grid
    @AppStorage(TabOverviewSize.key) private var cardSize: TabOverviewSize = .standard
    @AppStorage(TabOverviewArrangement.sortKey) private var sort: OpenTabSort = .manual
    @AppStorage(TabOverviewArrangement.groupKey) private var groupByHost = false

    @AppStorage(TabOverviewArrangement.islandsKey) private var showIslands = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SpotGroup {
                setting("Layout", selection: $layout, options: TabOverviewLayout.allCases, label: { $0.rawValue })
                setting("Tab size", selection: $cardSize, options: TabOverviewSize.allCases, label: { $0.rawValue })
                setting("Sort tabs", selection: $sort, options: OpenTabSort.allCases, label: { $0.label })
                Toggle("Show Tab Islands", isOn: $showIslands)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                Toggle("Group by website", isOn: $groupByHost)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
            }
            Text("Use Select Tabs in the overview menu to create islands. Hiding islands keeps the tabs open. Website grouping applies to the other tabs. Drag to reorder in Manual with website grouping off.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
                .padding(.horizontal, 16)
        }
    }

    private func setting<Value: Hashable>(
        _ title: String,
        selection: Binding<Value>,
        options: [Value],
        label: @escaping (Value) -> String
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { Text(label($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .accessibilityLabel(title)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
    }
}
