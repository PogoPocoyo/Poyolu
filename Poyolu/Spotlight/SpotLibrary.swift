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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
    @State private var preview: URL?
    @State private var previewAccess: DownloadManager.FileAccess?
    @State private var pendingFileDeletion: DownloadRecord?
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
                    if model.librarySection == .history && !model.history.entries.isEmpty {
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
                .padding(.bottom, PoyoluSpacing.bottom)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, PoyoluSpacing.screen)
        .foregroundStyle(.white)
        .background(Spot.pageBackground.ignoresSafeArea())
        .gesture(edgeBack)
        .quickLookPreview($preview)
        .onChange(of: preview) { _, url in if url == nil { previewAccess = nil } }
        .confirmationDialog("Delete downloaded file?",
                            isPresented: Binding(get: { pendingFileDeletion != nil },
                                                 set: { if !$0 { pendingFileDeletion = nil } }),
                            titleVisibility: .visible, presenting: pendingFileDeletion) { record in
            Button("Delete File", role: .destructive) {
                if !model.downloads.deleteFile(record.id) { model.showToast("Couldn’t delete the file. Check Files.") }
                pendingFileDeletion = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: { record in
            Text("“\(record.filename)” will be deleted from storage, not just removed from the list.")
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) {
                model.clearHistory(since: nil)
                model.showToast("History cleared")
            }
        }
        .preferredColorScheme(.dark)
    }

    private func close() {
        withAnimation(reduced || saving ? nil : PoyoluMotion.rearrange) { model.isShowingLibrary = false }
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
        case .bookmarks: "Bookmarks"
        case .downloads: "Downloads"
        }
    }

    private var historyEntries: [HistoryEntry] { model.history.search("", limit: 200) }

    @ViewBuilder private var list: some View {
        switch model.librarySection {
        case .history:
            if !model.recentlyClosed.isEmpty {
                SpotGroup {
                    ForEach(model.recentlyClosed.prefix(5)) { closed in
                        row(title: closed.title.isEmpty ? AddressResolver.displayHost(for: closed.url) : closed.title,
                            subtitle: AddressResolver.displayHost(for: closed.url), meta: "Closed",
                            site: closed.url) {
                            withAnimation(reduced || saving ? nil : PoyoluMotion.rearrange) { model.isShowingLibrary = false }
                            model.reopen(closed)
                        }
                    }
                }
                if !model.history.entries.isEmpty { SpotLabel("Earlier") }
            }
            if model.history.entries.isEmpty {
                empty("No history yet", "Pages you visit in normal tabs show up here.")
            } else {
                SpotGroup {
                    ForEach(historyEntries) { entry in
                        row(title: entry.title.isEmpty ? AddressResolver.displayHost(for: entry.url) : entry.title,
                            subtitle: AddressResolver.displayHost(for: entry.url), meta: when(entry.visitedAt),
                            site: entry.url) { openPage(entry.url) }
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
            BookmarksSection(open: openPage)
        case .downloads:
            let records = model.downloads.list.records
            if model.selectedMode == .private && !model.isPrivateLocked {
                PrivateTransferControls()
            }
            SpotGroup {
                QueueControls().padding(.horizontal, PoyoluSpacing.screen).padding(.vertical, 8)
            }.padding(.bottom, 12)
            if records.isEmpty {
                empty("No downloads", "Files you download in normal tabs show up here.")
            } else {
                SpotGroup {
                    ForEach(records) { record in
                        if record.state == .inProgress || record.state == .failed {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(record.filename).font(PoyoluTypography.result).lineLimit(2)
                                    if record.state == .inProgress {
                                        TransferStatus(record: record).font(.caption).foregroundStyle(Spot.secondary)
                                    } else {
                                        Text(record.reason ?? "Failed").font(.caption).foregroundStyle(Spot.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                if record.state == .inProgress || model.downloads.canRetry(record) {
                                    TransferActions(record: record)
                                }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .frame(minHeight: 60)
                            .contextMenu {
                                if record.state == .failed {
                                    Button("Remove from List", role: .destructive) { model.downloads.removeEntry(record.id) }
                                } else {
                                    Button("Cancel Download", role: .destructive) { model.downloads.cancel(record.id) }
                                }
                            }
                        } else {
                        row(title: record.filename, subtitle: AddressResolver.displayHost(for: record.sourceURL),
                            meta: meta(record), symbol: record.filename.lowercased().hasSuffix(".pdf") ? "doc.richtext" : "doc",
                            trailingSpace: record.state == .inProgress ? 38 : 0) {
                            guard record.state == .finished else { return }
                            if let file = model.downloads.previewFile(for: record) {
                                previewAccess = file
                                preview = file.url
                            } else if let folder = record.savedToFolder {
                                model.showToast("File unavailable here. Check “\(folder)” in Files.")
                            } else {
                                model.showToast("File unavailable. Check Poyolu’s Downloads folder in Files.")
                            }
                        }
                        .contextMenu {
                                Button { model.downloads.removeEntry(record.id) } label: {
                                    Label("Remove from List", systemImage: "minus.circle")
                                }
                                if record.state == .finished,
                                   record.savedToFolder == nil || record.externalFolderBookmark != nil {
                                    Button(role: .destructive) { pendingFileDeletion = record } label: {
                                        Label("Delete File…", systemImage: "trash")
                                    }
                                }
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

    private func row(title: String, subtitle: String, meta: String, site: URL? = nil, symbol: String = "doc",
                     trailingSpace: CGFloat = 0,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let site {
                    SiteIcon(url: site, size: 34)
                } else {
                    SpotIconSquare(symbol: symbol, color: .white.opacity(0.16), side: 34, radius: 10)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(PoyoluTypography.result).lineLimit(2)
                    Text(subtitle).font(PoyoluTypography.secondary).foregroundStyle(Spot.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(meta).font(PoyoluTypography.secondary).foregroundStyle(Spot.secondary).lineLimit(2)
            }
            .padding(.horizontal, PoyoluSpacing.screen)
            .padding(.trailing, trailingSpace)
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(PoyoluControls())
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

/// Bookmarks for one Space at a time (chips along the top), folders first,
/// then the bookmarks outside any folder. Hold a row for its options.
private struct BookmarksSection: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
    let open: (URL) -> Void
    @State private var spaceID: UUID?
    @State private var showingAll = false
    @State private var folderID: UUID?
    @State private var naming: NameRequest?
    @State private var name = ""

    private enum NameRequest: Identifiable, Equatable {
        case newFolder, renameFolder(UUID), renameBookmark(UUID)
        var id: String {
            switch self {
            case .newFolder: "new"
            case .renameFolder(let id): "f\(id)"
            case .renameBookmark(let id): "b\(id)"
            }
        }
    }

    private var space: UUID { spaceID ?? model.spaces.currentID }
    private var store: BookmarkStore { model.bookmarks }
    private var folder: BookmarkStore.Folder? { folderID.flatMap { id in store.folders.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            spaceChips
            if showingAll {
                if store.bookmarks.isEmpty {
                    Text("No bookmarks yet").foregroundStyle(Spot.secondary)
                } else {
                    SpotGroup {
                        ForEach(store.bookmarks) { bookmark in bookmarkRow(bookmark) }
                    }
                }
            } else {
                spaceBookmarks
            }
        }
        .alert(alertTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { saveName() }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) { naming = nil }
        }
        .onChange(of: spaceID) { _, _ in folderID = nil }
    }


    @ViewBuilder private var spaceBookmarks: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let folder {
                Button {
                    withAnimation(reduced || saving ? nil : PoyoluMotion.rearrange) { folderID = nil }
                } label: {
                    Label(model.spaces.space(space)?.name ?? "Bookmarks", systemImage: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                Text(folder.name).font(.system(size: 22, weight: .bold)).padding(.bottom, 8)
            }
            let folders = folderID == nil ? store.folderList(in: space) : []
            let items = store.items(in: space, folder: folderID)
            if folders.isEmpty && items.isEmpty {
                VStack(spacing: 6) {
                    Text(folderID == nil ? "No bookmarks in this Space" : "This folder is empty")
                        .font(.system(size: 17, weight: .semibold))
                    Text("Tap the star in a page's ··· menu to bookmark it in the current Space.")
                        .font(.system(size: 14)).foregroundStyle(Spot.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                SpotGroup {
                    ForEach(folders) { folder in
                        folderRow(folder)
                    }
                    ForEach(items) { bookmark in
                        bookmarkRow(bookmark)
                    }
                }
            }
            if folderID == nil {
                Color.clear.frame(height: 14)
                SpotGroup {
                    Button {
                        name = ""
                        naming = .newFolder
                    } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                            .font(.system(size: 16))
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var spaceChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                if model.profiles.hasAdditionalProfiles {
                    chip("All Bookmarks", on: showingAll) {
                        showingAll = true
                        folderID = nil
                    }
                }
                ForEach(model.spaces.spaces) { item in
                    chip(item.name, on: !showingAll && item.id == space) {
                        showingAll = false
                        spaceID = item.id
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .padding(.vertical, 5)
    }

    private func chip(_ title: String, symbol: String? = nil, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduced || saving ? nil : PoyoluMotion.rearrange) { action() }
        } label: {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .semibold)) }
                Text(title)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(on ? .white : .white.opacity(0.55))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Capsule().fill(Color.white.opacity(on ? 0.2 : 0.06)))
            .frame(minHeight: PoyoluSpacing.touch)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func folderRow(_ folder: BookmarkStore.Folder) -> some View {
        Button {
            withAnimation(reduced || saving ? nil : PoyoluMotion.rearrange) { folderID = folder.id }
        } label: {
            HStack(spacing: 12) {
                SpotIconSquare(symbol: "folder.fill", color: Color.white.opacity(0.16), side: 34, radius: 10)
                Text(folder.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(store.count(in: folder))").font(.system(size: 13)).foregroundStyle(Spot.secondary)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, PoyoluSpacing.screen)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                name = folder.name
                naming = .renameFolder(folder.id)
            } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) { store.removeFolder(folder.id) } label: {
                Label("Delete Folder", systemImage: "trash")
            }
        }
    }

    private func bookmarkRow(_ bookmark: BookmarkStore.Bookmark) -> some View {
        Button {
            open(bookmark.url)
        } label: {
            HStack(spacing: 12) {
                SiteIcon(url: bookmark.url, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bookmark.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(AddressResolver.displayHost(for: bookmark.url))
                        .font(.system(size: 13)).foregroundStyle(Spot.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, PoyoluSpacing.screen)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { UIPasteboard.general.url = bookmark.url } label: { Label("Copy Link", systemImage: "doc.on.doc") }
            Button {
                name = bookmark.title
                naming = .renameBookmark(bookmark.id)
            } label: { Label("Rename", systemImage: "pencil") }
            Menu {
                Button("Not in a Folder") { store.move(bookmark.id, to: nil, spaceID: bookmark.spaceID) }
                ForEach(store.folderList(in: bookmark.spaceID)) { folder in
                    Button(folder.name) { store.move(bookmark.id, to: folder.id, spaceID: folder.spaceID) }
                }
            } label: { Label("Move to Folder", systemImage: "folder") }
            Menu {
                ForEach(model.spaces.spaces) { item in
                    Button(item.name) { store.move(bookmark.id, to: nil, spaceID: item.id) }
                }
            } label: { Label("Move to Space", systemImage: "square.on.square") }
            Button(role: .destructive) { store.remove(bookmark.id) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private var alertTitle: String {
        switch naming {
        case .newFolder: "New Folder"
        case .renameFolder: "Rename Folder"
        case .renameBookmark: "Rename Bookmark"
        case nil: ""
        }
    }

    private func saveName() {
        switch naming {
        case .newFolder: store.addFolder(named: name, spaceID: space)
        case .renameFolder(let id): store.renameFolder(id, to: name)
        case .renameBookmark(let id): store.rename(id, to: name)
        case nil: break
        }
        naming = nil
    }
}
