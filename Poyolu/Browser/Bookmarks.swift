import Foundation
import Observation
import PoyoluCore

/// Bookmarks, kept per Space and in folders. Saved on device as
/// bookmarks.json next to the rest of Poyolu's state.
@MainActor
@Observable
final class BookmarkStore {
    struct Folder: Codable, Identifiable, Equatable {
        var id = UUID()
        var name: String
        var spaceID: UUID
    }

    struct Bookmark: Codable, Identifiable, Equatable {
        var id = UUID()
        var url: URL
        var title: String
        var spaceID: UUID
        /// Nil: at the top of its Space, outside any folder.
        var folderID: UUID?
        var added = Date()
    }

    private struct Saved: Codable {
        var folders: [Folder]
        var bookmarks: [Bookmark]
    }

    private(set) var folders: [Folder] = []
    private(set) var bookmarks: [Bookmark] = []
    @ObservationIgnored private let store: StateStore
    private static let file = "bookmarks.json"

    init(store: StateStore) {
        self.store = store
        if let saved = store.load(Saved.self, from: Self.file) {
            folders = saved.folders
            bookmarks = saved.bookmarks
        }
    }

    var isEmpty: Bool { bookmarks.isEmpty && folders.isEmpty }

    func folders(in spaceID: UUID) -> [Folder] {
        folders.filter { $0.spaceID == spaceID }
    }

    func bookmarks(in spaceID: UUID, folder: UUID?) -> [Bookmark] {
        bookmarks.filter { $0.spaceID == spaceID && $0.folderID == folder }
    }

    func count(in folder: Folder) -> Int {
        bookmarks.filter { $0.folderID == folder.id }.count
    }

    /// The bookmark for a page anywhere, if it has one.
    func bookmark(for url: URL?) -> Bookmark? {
        guard let url else { return nil }
        let key = Self.key(url)
        return bookmarks.first { Self.key($0.url) == key }
    }

    @discardableResult
    func add(url: URL, title: String, spaceID: UUID, folderID: UUID? = nil) -> Bookmark {
        if let existing = bookmark(for: url) { return existing }
        let bookmark = Bookmark(url: url, title: title.isEmpty ? AddressResolver.displayHost(for: url) : title,
                                spaceID: spaceID, folderID: folderID)
        bookmarks.insert(bookmark, at: 0)
        save()
        return bookmark
    }

    func remove(_ id: UUID) {
        bookmarks.removeAll { $0.id == id }
        save()
    }

    func rename(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        bookmarks[index].title = trimmed
        save()
    }

    /// Moves a bookmark into a folder (nil: out of folders), and into that
    /// folder's Space.
    func move(_ id: UUID, to folderID: UUID?, spaceID: UUID) {
        guard let index = bookmarks.firstIndex(where: { $0.id == id }) else { return }
        bookmarks[index].folderID = folderID
        bookmarks[index].spaceID = spaceID
        save()
    }

    @discardableResult
    func addFolder(named name: String, spaceID: UUID) -> Folder {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = Folder(name: trimmed.isEmpty ? "New Folder" : trimmed, spaceID: spaceID)
        folders.append(folder)
        save()
        return folder
    }

    func renameFolder(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].name = trimmed
        save()
    }

    /// Deletes a folder; its bookmarks stay, at the top of the Space.
    func removeFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        for index in bookmarks.indices where bookmarks[index].folderID == id {
            bookmarks[index].folderID = nil
        }
        save()
    }

    /// A deleted Space's bookmarks and folders move to another Space.
    func spaceRemoved(_ id: UUID, fallback: UUID) {
        guard bookmarks.contains(where: { $0.spaceID == id }) || folders.contains(where: { $0.spaceID == id }) else { return }
        for index in bookmarks.indices where bookmarks[index].spaceID == id { bookmarks[index].spaceID = fallback }
        for index in folders.indices where folders[index].spaceID == id { folders[index].spaceID = fallback }
        save()
    }

    /// One-time: the pages starred before folders existed become bookmarks
    /// in the current Space.
    func adopt(_ pins: [Pin], spaceID: UUID) {
        let flag = "poyolu.bookmarks.adoptedPins"
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        UserDefaults.standard.set(true, forKey: flag)
        for pin in pins.reversed() where bookmark(for: pin.url) == nil {
            bookmarks.insert(Bookmark(url: pin.url, title: pin.title, spaceID: spaceID), at: 0)
        }
        save()
    }

    private func save() {
        try? store.save(Saved(folders: folders, bookmarks: bookmarks), to: Self.file)
    }

    /// The same page with or without a trailing slash or fragment.
    private static func key(_ url: URL) -> String {
        var text = url.absoluteString
        if let hash = text.firstIndex(of: "#") { text = String(text[..<hash]) }
        while text.hasSuffix("/") { text.removeLast() }
        return text.lowercased()
    }
}
