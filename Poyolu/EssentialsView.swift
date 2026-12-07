import PoyoluCore
import SwiftUI

/// The new-tab page: a grid of pinned sites.
struct EssentialsView: View {
    @Environment(BrowserModel.self) private var model
    @State private var renaming: Pin?
    @State private var renameText = ""
    @State private var isManaging = false

    private let columns = [GridItem(.adaptive(minimum: 84, maximum: 110), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.selectedMode == .private {
                    privateNotice
                }
                HStack {
                    Text("Essentials")
                        .font(.title2.weight(.semibold))
                    Spacer()
                    if !model.essentials.pins.isEmpty {
                        Button("Edit") { isManaging = true }
                    }
                }
                if model.essentials.pins.isEmpty {
                    emptyState
                } else {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(Array(model.essentials.pins.enumerated()), id: \.element.id) { index, pin in
                            tile(pin, index: index)
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Color(.systemGroupedBackground))
        .alert("Rename Pin", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let pin = renaming { model.renamePin(pin.id, to: renameText) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .sheet(isPresented: $isManaging) {
            ManageEssentialsView()
                .environment(model)
        }
    }

    private func tile(_ pin: Pin, index: Int) -> some View {
        Button {
            model.open(pin)
        } label: {
            VStack(spacing: 6) {
                SiteMonogram(title: pin.title, url: pin.url)
                Text(pin.title)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pin.title)
        .contextMenu {
            Button {
                renameText = pin.title
                renaming = pin
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            if index > 0 {
                Button { model.shiftPin(pin.id, by: -1) } label: {
                    Label("Move Earlier", systemImage: "arrow.left")
                }
            }
            if index < model.essentials.pins.count - 1 {
                Button { model.shiftPin(pin.id, by: 1) } label: {
                    Label("Move Later", systemImage: "arrow.right")
                }
            }
            Button(role: .destructive) { model.removePin(pin.id) } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No pinned sites yet")
                .font(.headline)
            Text("Open a page, then choose Pin to Essentials from the \(Image(systemName: "ellipsis.circle")) menu.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
    }

    private var privateNotice: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "eyeglasses")
                .font(.title2)
                .foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 4) {
                Text("Private Tab")
                    .font(.headline)
                Text("This tab has its own cookies and storage, kept only in memory. Poyolu doesn't restore it on relaunch or include it in backups.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.purple.opacity(0.12)))
    }
}

/// A list for renaming, reordering and removing pins.
struct ManageEssentialsView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var renaming: Pin?
    @State private var renameText = ""

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.essentials.pins) { pin in
                    Button {
                        renameText = pin.title
                        renaming = pin
                    } label: {
                        HStack(spacing: 12) {
                            SiteMonogram(title: pin.title, url: pin.url, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pin.title).foregroundStyle(.primary)
                                Text(AddressResolver.displayHost(for: pin.url))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "pencil")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityHint("Renames this pin")
                }
                .onMove { model.movePins(fromOffsets: $0, toOffset: $1) }
                .onDelete { offsets in
                    for id in offsets.map({ model.essentials.pins[$0].id }) { model.removePin(id) }
                }
            }
            .navigationTitle("Edit Essentials")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("Tap a pin to rename it. Tap Edit to reorder, or swipe left to remove.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
            }
            .overlay {
                if model.essentials.pins.isEmpty {
                    ContentUnavailableView("No Pinned Sites", systemImage: "pin",
                                           description: Text("Pinned pages appear here."))
                }
            }
            .alert("Rename Pin", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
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
