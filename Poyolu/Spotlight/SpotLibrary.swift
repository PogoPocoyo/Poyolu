import PoyoluCore
import PoyoluSync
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
        case .bookmarks: "Bookmarks"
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
                if !model.recentlyClosed.isEmpty {
                    SpotGroup {
                        ForEach(model.recentlyClosed.prefix(5)) { closed in
                            row(title: closed.title.isEmpty ? AddressResolver.displayHost(for: closed.url) : closed.title,
                                subtitle: AddressResolver.displayHost(for: closed.url), meta: "Closed",
                                symbol: "arrow.uturn.backward", color: spotSiteColor(closed.url)) {
                                withAnimation(Spot.motion) { model.isShowingLibrary = false }
                                model.reopen(closed)
                            }
                        }
                    }
                    SpotLabel("Earlier")
                }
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
            BookmarksSection(open: openPage)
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

/// Bookmarks for one Space at a time (chips along the top), folders first,
/// then the bookmarks outside any folder. Hold a row for its options.
private struct BookmarksSection: View {
    @Environment(BrowserModel.self) private var model
    @Environment(SyncModel.self) private var sync
    let open: (URL) -> Void
    /// Showing Zen's bookmarks (synced both ways) instead of a Space's.
    @State private var showsZen = false
    @State private var spaceID: UUID?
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
            if showsZen {
                ZenBookmarksList(open: open)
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

    private var showsZenChip: Bool { sync.isSignedIn || model.zen.hasBookmarks }

    @ViewBuilder private var spaceBookmarks: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let folder {
                Button {
                    withAnimation(Spot.motion) { folderID = nil }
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
                ForEach(model.spaces.spaces) { item in
                    chip(item.name, on: !showsZen && item.id == space) {
                        showsZen = false
                        spaceID = item.id
                    }
                }
                if showsZenChip {
                    chip("Zen", symbol: "arrow.triangle.2.circlepath", on: showsZen) { showsZen = true }
                }
            }
        }
        .scrollIndicators(.hidden)
        .padding(.vertical, 10)
    }

    private func chip(_ title: String, symbol: String? = nil, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) { action() }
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
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func folderRow(_ folder: BookmarkStore.Folder) -> some View {
        Button {
            withAnimation(Spot.motion) { folderID = folder.id }
        } label: {
            HStack(spacing: 12) {
                SpotIconSquare(symbol: "folder.fill", color: Color.white.opacity(0.16), side: 34, radius: 10)
                Text(folder.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(store.count(in: folder))").font(.system(size: 13)).foregroundStyle(Spot.secondary)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 16)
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
                SpotIconSquare(symbol: "star.fill", color: spotSiteColor(bookmark.url), side: 34, radius: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bookmark.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(AddressResolver.displayHost(for: bookmark.url))
                        .font(.system(size: 13)).foregroundStyle(Spot.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16)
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
            if showsZenChip {
                Button {
                    model.zen.addBookmark(url: bookmark.url, title: bookmark.title)
                    model.showToast("Added to Zen's Other Bookmarks")
                } label: { Label("Add to Zen Bookmarks", systemImage: "arrow.triangle.2.circlepath") }
            }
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

/// Zen's bookmarks, folders included, synced both ways with the account.
private struct ZenBookmarksList: View {
    @Environment(BrowserModel.self) private var model
    @Environment(SyncModel.self) private var sync
    let open: (URL) -> Void
    /// The folders opened, from a root down.
    @State private var path: [String] = []
    @State private var naming: NameRequest?
    @State private var name = ""

    private enum NameRequest: Identifiable, Equatable {
        case newFolder(String), rename(String)
        var id: String {
            switch self {
            case .newFolder(let id): "n\(id)"
            case .rename(let id): "r\(id)"
            }
        }
    }

    private var zen: ZenSyncStore { model.zen }
    private var folderID: String? { path.last }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let folderID, let folder = zen.node(folderID) {
                Button {
                    withAnimation(Spot.motion) { _ = path.popLast() }
                } label: {
                    Label(path.count > 1 ? zen.node(path[path.count - 2]).map(zen.title(of:)) ?? "Zen" : "Zen",
                          systemImage: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                Text(zen.title(of: folder)).font(.system(size: 22, weight: .bold)).padding(.bottom, 8)
            }
            let items = folderID.map(zen.children(of:)) ?? zen.roots
            if items.isEmpty {
                VStack(spacing: 6) {
                    Text(emptyTitle).font(.system(size: 17, weight: .semibold))
                    Text(emptyDetail)
                        .font(.system(size: 14)).foregroundStyle(Spot.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                SpotGroup {
                    ForEach(items) { node in
                        if node.kind == .folder { folderRow(node) } else { bookmarkRow(node) }
                    }
                }
            }
            if let folderID {
                Color.clear.frame(height: 14)
                SpotGroup {
                    actionRow("New Folder", symbol: "folder.badge.plus") {
                        name = ""
                        naming = .newFolder(folderID)
                    }
                    if let page = model.selectedTab?.url, AddressResolver.isStorableWebURL(page) {
                        actionRow("Add Current Page Here", symbol: "plus") {
                            zen.addBookmark(url: page, title: model.selectedTab?.title ?? "", to: folderID)
                        }
                    }
                }
            }
            statusLine
        }
        .alert(namingTitle,
               isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { saveName() }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) { naming = nil }
        }
        .onChange(of: zen.nodes) { _, nodes in
            // A folder deleted in Zen while open here.
            while let last = path.last, nodes[last] == nil { path.removeLast() }
        }
    }

    private var namingTitle: String {
        switch naming {
        case .newFolder: "New Folder"
        case .rename: "Rename"
        case nil: ""
        }
    }

    private var emptyTitle: String {
        if folderID != nil { return "This folder is empty" }
        return sync.isSignedIn ? (zen.lastSynced == nil ? "Syncing Zen's bookmarks…" : "No bookmarks in Zen") : "Not signed in"
    }

    private var emptyDetail: String {
        if folderID != nil { return "Bookmarks added here appear in Zen after the next sync." }
        return sync.isSignedIn
            ? "Bookmarks and folders you make in Zen show up here, and changes here go back to Zen."
            : "Sign in with your Mozilla account in Settings to sync Zen's bookmarks."
    }

    @ViewBuilder private var statusLine: some View {
        let text: String? = if let error = zen.lastError {
            "Zen sync didn't finish: \(error)"
        } else if zen.isSyncing {
            "Syncing with Zen…"
        } else if let last = zen.lastSynced {
            "Synced with Zen \(last.formatted(.relative(presentation: .named)))"
        } else {
            nil
        }
        if let text {
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(Spot.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
                .onTapGesture { Task { await sync.refresh() } }
        }
    }

    private func actionRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 16))
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func folderRow(_ node: BookmarkNode) -> some View {
        Button {
            withAnimation(Spot.motion) { path.append(node.id) }
        } label: {
            HStack(spacing: 12) {
                SpotIconSquare(symbol: node.id == "toolbar" ? "menubar.rectangle" : "folder.fill",
                               color: Color.white.opacity(0.16), side: 34, radius: 10)
                Text(zen.title(of: node)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(zen.children(of: node.id).count)").font(.system(size: 13)).foregroundStyle(Spot.secondary)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !node.isRoot {
                Button {
                    name = node.title
                    naming = .rename(node.id)
                } label: { Label("Rename", systemImage: "pencil") }
                moveMenu(node)
                Button(role: .destructive) { zen.remove(node.id) } label: {
                    Label("Delete Folder", systemImage: "trash")
                }
            }
        }
    }

    private func bookmarkRow(_ node: BookmarkNode) -> some View {
        let url = node.url.flatMap(URL.init(string:))
        return Button {
            if let url { open(url) }
        } label: {
            HStack(spacing: 12) {
                SpotIconSquare(symbol: "star.fill", color: spotSiteColor(url), side: 34, radius: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(zen.title(of: node)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Text(url.map { AddressResolver.displayHost(for: $0) } ?? "")
                        .font(.system(size: 13)).foregroundStyle(Spot.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let url {
                Button { UIPasteboard.general.url = url } label: { Label("Copy Link", systemImage: "doc.on.doc") }
            }
            Button {
                name = node.title
                naming = .rename(node.id)
            } label: { Label("Rename", systemImage: "pencil") }
            moveMenu(node)
            Button(role: .destructive) { zen.remove(node.id) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func moveMenu(_ node: BookmarkNode) -> some View {
        Menu {
            ForEach(zen.folderTree()) { entry in
                if entry.node.id != node.id && entry.node.id != node.parentID {
                    Button(String(repeating: "   ", count: entry.depth) + zen.title(of: entry.node)) {
                        withAnimation(Spot.motion) { zen.move(node.id, to: entry.node.id) }
                    }
                }
            }
        } label: { Label("Move to Folder", systemImage: "folder") }
    }

    private func saveName() {
        switch naming {
        case .newFolder(let parent): zen.addFolder(named: name, to: parent)
        case .rename(let id): zen.rename(id, to: name)
        case nil: break
        }
        naming = nil
    }
}
