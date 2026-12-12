import PoyoluCore
import SwiftUI
import UIKit

enum LibrarySection: String, CaseIterable, Identifiable {
    case history, bookmarks, downloads

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .history: "clock"
        case .bookmarks: "book"
        case .downloads: "arrow.down.circle"
        }
    }
}

/// History, bookmarks (your Essentials) and downloads on one full page,
/// switched with a glass segmented bar at the bottom.
struct LibraryView: View {
    @Environment(BrowserModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            switch model.librarySection {
            case .history: HistoryView(onDone: close)
            case .bookmarks: BookmarksView(onDone: close)
            case .downloads: DownloadsView(onDone: close)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Picker("Library", selection: $model.librarySection) {
                ForEach(LibrarySection.allCases) { section in
                    Label(section.title, systemImage: section.symbol).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .padding(8)
            .glassSurface(Capsule(), interactive: false)
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
        .gesture(edgeBack)
    }

    private func close() {
        withAnimation(.poyoluRecede) { model.isShowingLibrary = false }
    }

    /// Swipe in from the left edge to go back, as on any pushed screen.
    private var edgeBack: some Gesture {
        DragGesture(minimumDistance: 20)
            .onEnded { value in
                if value.startLocation.x < 28, value.translation.width > 90 { close() }
            }
    }
}

/// Your Essentials, as bookmarks: tap to open, edit to rename, reorder
/// or remove.
struct BookmarksView: View {
    @Environment(BrowserModel.self) private var model
    var onDone: () -> Void
    @State private var renaming: Pin?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.essentials.pins) { pin in
                    Button {
                        model.load(pin.url)
                        onDone()
                    } label: {
                        HStack(spacing: 12) {
                            SiteMonogram(title: pin.title, url: pin.url, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pin.title).foregroundStyle(.primary)
                                Text(AddressResolver.displayHost(for: pin.url))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contextMenu {
                        Button {
                            renameText = pin.title
                            renaming = pin
                        } label: { Label("Rename", systemImage: "pencil") }
                        Button { UIPasteboard.general.url = pin.url } label: { Label("Copy Link", systemImage: "link") }
                        Button(role: .destructive) { model.removePin(pin.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
                .onMove { model.movePins(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    for id in offsets.map({ model.essentials.pins[$0].id }) { model.removePin(id) }
                }
            }
            .navigationTitle("Bookmarks")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { SheetDoneButton { onDone() } }
            }
            .overlay {
                if model.essentials.pins.isEmpty {
                    ContentUnavailableView("No Bookmarks", systemImage: "book",
                                           description: Text("Add a page from its page menu."))
                }
            }
            .alert("Rename Bookmark", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    if let pin = renaming { model.renamePin(pin.id, to: renameText) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }
}
