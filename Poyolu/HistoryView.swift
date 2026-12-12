import PoyoluCore
import SwiftUI
import UIKit

/// Normal browsing history, grouped by day. Private tabs never appear here.
struct HistoryView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Set when shown inside the Library, which closes as a whole.
    var onDone: (() -> Void)? = nil
    @State private var query = ""
    @State private var isConfirmingClear = false
    @State private var siteToForget: String?

    var body: some View {
        let entries = model.history.search(query)
        let groups = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.visitedAt) }
        let days = groups.keys.sorted(by: >)
        NavigationStack {
            List {
                ForEach(days, id: \.self) { day in
                    Section(dayTitle(day)) {
                        ForEach(groups[day] ?? []) { entry in
                            Button { model.openHistoryEntry(entry) } label: { row(entry) }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    Button(role: .destructive) { model.removeHistoryEntry(entry.id) } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                                .contextMenu {
                                    Button { UIPasteboard.general.url = entry.url } label: { Label("Copy Link", systemImage: "link") }
                                    if let site = SiteKey.site(for: entry.url) {
                                        Button(role: .destructive) { siteToForget = site } label: {
                                            Label("Forget \(site)", systemImage: "trash")
                                        }
                                    }
                                }
                        }
                    }
                }
            }
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "No History" : "No Results", systemImage: "clock",
                                           description: Text(query.isEmpty ? "Pages you visit in normal tabs appear here." : ""))
                }
            }
            .searchable(text: $query, prompt: "Search History")
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear…") { isConfirmingClear = true }
                        .disabled(model.history.entries.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetDoneButton { if let onDone { onDone() } else { dismiss() } }
                }
            }
            .confirmationDialog("Clear History", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                Button("The Last Hour", role: .destructive) { model.clearHistory(since: Date().addingTimeInterval(-3600)) }
                Button("Today", role: .destructive) { model.clearHistory(since: Calendar.current.startOfDay(for: Date())) }
                Button("All History", role: .destructive) { model.clearHistory(since: nil) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes history only. Cookies and website data stay unless you forget a site.")
            }
            .confirmationDialog("Forget \(siteToForget ?? "")?",
                                isPresented: Binding(get: { siteToForget != nil }, set: { if !$0 { siteToForget = nil } }),
                                titleVisibility: .visible, presenting: siteToForget) { site in
                Button("Forget This Site", role: .destructive) {
                    Task { await model.forgetSite(site) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { site in
                Text("Removes history, site settings, cookies and website data for \(site) and its subdomains. You'll be signed out of it in normal tabs.")
            }
        }
    }

    private func row(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 12) {
            SiteMonogram(title: entry.title, url: entry.url, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? AddressResolver.displayHost(for: entry.url) : entry.title)
                    .lineLimit(1)
                Text(AddressResolver.displayHost(for: entry.url))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(entry.visitedAt, style: .time)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private func dayTitle(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .complete, time: .omitted)
    }
}
