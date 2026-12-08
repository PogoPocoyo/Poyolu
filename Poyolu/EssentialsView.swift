import PoyoluCore
import SwiftUI

/// The new-tab page: a greeting over drifting colours from your last page,
/// with Essentials as glass discs that fall into place.
struct EssentialsView: View {
    @Environment(BrowserModel.self) private var model
    @State private var renaming: Pin?
    @State private var renameText = ""
    @State private var isManaging = false
    @State private var appeared = false

    private let columns = [GridItem(.adaptive(minimum: 72, maximum: 96), spacing: 10)]

    var body: some View {
        ZStack {
            DriftBackground(image: model.anyPageSnapshot())
                .overlay(LinearGradient(colors: [hue.opacity(0.55), hue.opacity(0.2), .black.opacity(0.45)],
                                        startPoint: .top, endPoint: .bottom))
                .animation(.easeInOut(duration: 0.6), value: model.spaces.currentID)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    topRow
                    DisplayTitle(text: greeting, size: 46)
                        .padding(.top, 44)
                        .cascade(0, visible: appeared)
                    Text(subtitle)
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.inkSecondary)
                        .padding(.top, 10)
                        .cascade(1, visible: appeared)
                    if model.selectedMode == .private {
                        privateNotice
                            .padding(.top, 22)
                            .cascade(2, visible: appeared)
                    }
                    HStack {
                        Text("Favourites")
                            .font(.system(size: 13, weight: .semibold))
                            .textCase(.uppercase)
                            .tracking(1.2)
                            .foregroundStyle(Theme.inkSecondary)
                        Spacer()
                        if !model.essentials.pins.isEmpty {
                            Button("Edit") { isManaging = true }
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.ink)
                        }
                    }
                    .padding(.top, 34)
                    .padding(.bottom, 14)
                    if model.essentials.pins.isEmpty {
                        emptyState
                            .cascade(3, visible: appeared)
                    } else {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(Array(model.essentials.pins.enumerated()), id: \.element.id) { index, pin in
                                tile(pin, index: index)
                                    .cascade(index + 3, visible: appeared)
                            }
                        }
                    }
                    let later = min(model.essentials.pins.count, 12) + 4
                    privacyCard
                        .padding(.top, 30)
                        .cascade(later, visible: appeared)
                    if model.selectedMode == .normal {
                        let recent = recentVisits
                        if !recent.isEmpty {
                            sectionLabel("Recently visited")
                                .padding(.top, 30)
                                .padding(.bottom, 12)
                                .cascade(later + 1, visible: appeared)
                            VStack(spacing: 6) {
                                ForEach(Array(recent.enumerated()), id: \.element.id) { index, entry in
                                    recentRow(entry)
                                        .cascade(later + 2 + index, visible: appeared)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 130)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.immediately)
            .foregroundStyle(Theme.ink)
        }
        .onAppear { appeared = true }
        .onDisappear { appeared = false }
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

    private var topRow: some View {
        HStack {
            Button {
                model.isShowingSyncedTabs = true
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 0.9, green: 0.81, blue: 0.62)).frame(width: 8, height: 8)
                    Text("Synced tabs")
                }
                .font(.system(size: 15, weight: .medium))
                .padding(.horizontal, 18)
                .frame(height: 44)
                .glassSurface(Capsule())
            }
            .buttonStyle(SinkButtonStyle())
            Spacer()
            glassIconButton("gearshape", "Settings", size: 44) { model.isShowingSettings = true }
        }
        .foregroundStyle(Theme.ink)
    }

    private var hue: Color {
        model.selectedMode == .private ? Theme.privateTint : model.spaces.current.color
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .textCase(.uppercase)
            .tracking(1.2)
            .foregroundStyle(Theme.inkSecondary)
    }

    /// The last few distinct sites visited.
    private var recentVisits: [HistoryEntry] {
        var hosts = Set<String>()
        var list: [HistoryEntry] = []
        for entry in model.history.entries {
            guard hosts.insert(AddressResolver.displayHost(for: entry.url)).inserted else { continue }
            list.append(entry)
            if list.count == 4 { break }
        }
        return list
    }

    private func recentRow(_ entry: HistoryEntry) -> some View {
        Button {
            model.load(entry.url)
        } label: {
            HStack(spacing: 12) {
                SiteMonogram(title: entry.title, url: entry.url, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title.isEmpty ? AddressResolver.displayHost(for: entry.url) : entry.title)
                        .font(.system(size: 15))
                        .lineLimit(1)
                    Text(AddressResolver.displayHost(for: entry.url))
                        .font(.caption)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(entry.visitedAt, style: .relative)
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            .padding(10)
            .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, dark: true)
        }
        .buttonStyle(SinkButtonStyle())
    }

    private var privacyCard: some View {
        let on = model.settings.contentBlocking
        let count = model.trackersBlockedInOpenTabs
        let message: String
        if !on {
            message = "Content blocking is off. Turn it on in Settings."
        } else if count == 0 {
            message = "No trackers caught in your open tabs yet."
        } else {
            message = "\(count) tracker\(count == 1 ? "" : "s") blocked across your open tabs."
        }
        return HStack(spacing: 14) {
            Image(systemName: on ? "shield.lefthalf.filled" : "shield.slash")
                .font(.system(size: 22, weight: .regular))
                .frame(width: 46, height: 46)
                .background(Circle().fill(Color.white.opacity(0.12)))
            VStack(alignment: .leading, spacing: 3) {
                Text("Privacy report")
                    .font(.system(size: 16, weight: .semibold))
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSecondary)
            }
            Spacer(minLength: 0)
            if on {
                Text("\(count)")
                    .font(Theme.display(34))
                    .contentTransition(.numericText())
            }
        }
        .padding(16)
        .glassSurface(RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false, dark: true)
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "Good\nmorning."
        case 12..<18: "Good\nafternoon."
        case 18..<23: "Good\nevening."
        default: "Still up,\nnight owl?"
        }
    }

    private var subtitle: String {
        if model.selectedMode == .private { return "Nothing here is kept after you close it." }
        let count = model.essentials.pins.count
        return count == 0 ? "Where to next?" : "Your \(count) essential\(count == 1 ? "" : "s"), one tap away."
    }

    private func tile(_ pin: Pin, index: Int) -> some View {
        Button {
            model.open(pin)
        } label: {
            VStack(spacing: 8) {
                SiteMonogram(title: pin.title, url: pin.url, size: 60)
                Text(pin.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .foregroundStyle(Theme.ink.opacity(0.88))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(SinkButtonStyle())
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
                .font(.system(size: 18, weight: .regular))
            Text("Open a page, then choose Pin to Essentials from the \(Image(systemName: "ellipsis")) menu.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSecondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false, dark: true)
    }

    private var privateNotice: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "eyeglasses")
                .font(.title2)
            VStack(alignment: .leading, spacing: 4) {
                Text("Private Tab")
                    .font(.headline)
                Text("This tab has its own cookies and storage, kept only in memory. Poyolu doesn't restore it on relaunch or include it in backups.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSecondary)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(RoundedRectangle(cornerRadius: 26, style: .continuous),
                      tint: Theme.privateTint.opacity(0.35), interactive: false)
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
