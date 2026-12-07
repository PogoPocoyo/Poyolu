import PoyoluCore
import SwiftUI

/// Card grid of open tabs, with separate Normal and Private sections.
struct TabSwitcherView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var mode: BrowsingMode

    init(initialMode: BrowsingMode) {
        _mode = State(initialValue: initialMode)
    }

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 14)]

    var body: some View {
        let tabs = model.tabs.tabs(in: mode)
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(tabs) { tab in
                        TabCard(tab: tab, isSelected: tab.id == model.tabs.selectedID,
                                select: { model.select(tab.id) },
                                close: { withAnimation { model.close(tab.id) } })
                    }
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .overlay {
                if mode == .private && model.isPrivateLocked && !tabs.isEmpty {
                    PrivateLockView()
                } else if tabs.isEmpty {
                    ContentUnavailableView(
                        mode == .private ? "No Private Tabs" : "No Tabs",
                        systemImage: mode == .private ? "eyeglasses" : "square.on.square",
                        description: Text(mode == .private
                                          ? "Private tabs keep their cookies and storage in memory and are never restored or backed up."
                                          : "Tap + to open a tab."))
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("Section", selection: $mode) {
                    Text("Normal (\(model.tabs.tabs(in: .normal).count))").tag(BrowsingMode.normal)
                    Text("Private (\(model.tabs.tabs(in: .private).count))").tag(BrowsingMode.private)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle("Tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        model.newTab(mode: mode)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(mode == .private ? "New Private Tab" : "New Tab")
                }
                if mode == .private && tabs.count > 1 && !model.isPrivateLocked {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Close All Private Tabs", role: .destructive) { model.closeAllPrivateTabs() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .tint(mode == .private ? Color.purple : Color.accentColor)
        }
    }
}

private struct TabCard: View {
    let tab: TabRecord
    let isSelected: Bool
    let select: () -> Void
    let close: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: select) {
                VStack(alignment: .leading, spacing: 10) {
                    SiteMonogram(title: tab.displayTitle, url: tab.url, size: 40)
                    Spacer(minLength: 0)
                    Text(tab.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.primary)
                    Text(tab.url == nil ? "New Tab" : AddressResolver.displayHost(for: tab.url))
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.clear), lineWidth: 2.5)
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(tab.displayTitle), \(AddressResolver.displayHost(for: tab.url))")
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color(.tertiarySystemFill)))
                    .foregroundStyle(.secondary)
                    .padding(8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close \(tab.displayTitle)")
        }
    }
}
