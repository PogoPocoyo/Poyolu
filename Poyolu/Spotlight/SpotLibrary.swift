import PoyoluCore
import QuickLook
import SwiftUI

enum LibrarySection: String, CaseIterable, Identifiable {
    case history, bookmarks, downloads

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// History, bookmarks and downloads on one full page, as in the mockup:
/// a big "Library" title, a segmented switch, and rows on a card.
struct LibraryView: View {
    @Environment(BrowserModel.self) private var model
    @State private var preview: URL?
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SpotHeader(title: "Library", back: close)
            SpotSegments(options: LibrarySection.allCases.map { ($0, $0.title) },
                         selection: model.librarySection) { model.librarySection = $0 }
                .padding(.top, 12)
            ScrollView {
                VStack(spacing: 0) {
                    SpotLabel(head)
                    list
                    if model.librarySection == .history && !historyEntries.isEmpty {
                        Color.clear.frame(height: 14)
                        SpotGroup {
                            Button { confirmClear = true } label: {
                                Text("Clear history")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.38))
                                    .frame(maxWidth: .infinity, minHeight: 52)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .padding(.top, 8)
        }
        .padding(.horizontal, 16)
        .foregroundStyle(.white)
        .background(Spot.pageBackground.ignoresSafeArea())
        .gesture(edgeBack)
        .quickLookPreview($preview)
        .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) {
                model.clearHistory(since: nil)
                model.showToast("History cleared")
            }
        }
        .preferredColorScheme(.dark)
    }

    private func close() {
        withAnimation(Spot.motion) { model.isShowingLibrary = false }
    }

    private var edgeBack: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                if value.startLocation.x < 28, value.translation.width > 90 { close() }
            }
    }

    private var head: String {
        switch model.librarySection {
        case .history: "Recent"
        case .bookmarks: "Favorites"
        case .downloads: "Downloads"
        }
    }

    private var historyEntries: [HistoryEntry] { Array(model.history.search("").prefix(200)) }

    @ViewBuilder private var list: some View {
        switch model.librarySection {
        case .history:
            if historyEntries.isEmpty {
                empty("No history yet", "Pages you visit in normal tabs show up here.")
            } else {
                SpotGroup {
                    ForEach(historyEntries) { entry in
                        row(title: entry.title.isEmpty ? AddressResolver.displayHost(for: entry.url) : entry.title,
                            subtitle: AddressResolver.displayHost(for: entry.url), meta: when(entry.visitedAt),
                            symbol: "link", color: spotSiteColor(entry.url)) { openPage(entry.url) }
                            .contextMenu {
                                Button { UIPasteboard.general.url = entry.url } label: { Label("Copy Link", systemImage: "link") }
                                Button(role: .destructive) { model.removeHistoryEntry(entry.id) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
            }
        case .bookmarks:
            if model.essentials.pins.isEmpty {
                empty("No bookmarks yet", "Tap the star in a page's ··· menu to add one.")
            } else {
                SpotGroup {
                    ForEach(model.essentials.pins) { pin in
                        row(title: pin.title, subtitle: AddressResolver.displayHost(for: pin.url), meta: "",
                            symbol: "star.fill", color: spotSiteColor(pin.url)) { openPage(pin.url) }
                            .contextMenu {
                                Button { UIPasteboard.general.url = pin.url } label: { Label("Copy Link", systemImage: "link") }
                                Button(role: .destructive) { model.removePin(pin.id) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
            }
        case .downloads:
            let records = model.downloads.list.records
            if records.isEmpty {
                empty("No downloads", "Files you download in normal tabs show up here.")
            } else {
                SpotGroup {
                    ForEach(records) { record in
                        row(title: record.filename, subtitle: AddressResolver.displayHost(for: record.sourceURL),
                            meta: meta(record), symbol: record.filename.lowercased().hasSuffix(".pdf") ? "doc.richtext" : "doc",
                            color: Color.white.opacity(0.16)) {
                            preview = model.downloads.fileURL(for: record)
                            if preview == nil, record.savedToFolder != nil { model.showToast("Saved in Files") }
                        }
                        .contextMenu {
                            Button(role: .destructive) { model.downloads.remove(record.id) } label: {
                                Label("Remove from List", systemImage: "trash")
                            }
                        }
                    }
                }
            }
        }
    }

    private func openPage(_ url: URL) {
        close()
        model.load(url)
    }

    private func row(title: String, subtitle: String, meta: String, symbol: String, color: Color,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SpotIconSquare(symbol: symbol, color: color, side: 34, radius: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Spot.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(meta).font(.system(size: 13)).foregroundStyle(Spot.secondary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func empty(_ title: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(text).font(.system(size: 14)).foregroundStyle(Spot.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private func when(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    private func meta(_ record: DownloadRecord) -> String {
        switch record.state {
        case .inProgress:
            let progress = model.downloads.activeProgress[record.id] ?? 0
            return "\(Int(progress * 100))%"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .finished: return ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file)
        }
    }
}
