import PoyoluCore
import SwiftUI

/// The start page, as panes of frosted glass over a lake at dusk (or the
/// last page's drifting colours, if chosen in Settings): the space you're
/// in, your Essentials, the last sites you visited, and what the blocker
/// caught. The panes sit in the top half, so the scene's horizon shows
/// below them.
struct EssentialsView: View {
    @Environment(BrowserModel.self) private var model
    @AppStorage(PoyoluBackdrop.storageKey) private var backdropChoice = PoyoluBackdrop.standard.rawValue
    @State private var renaming: Pin?
    @State private var renameText = ""
    @State private var isManaging = false
    @State private var appeared = false

    var body: some View {
        ZStack {
            backdrop
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    topRow
                        .cascade(0, visible: appeared)
                    if model.selectedMode == .private {
                        privateNotice
                            .padding(.horizontal, 16)
                            .cascade(1, visible: appeared)
                    }
                    favourites
                        .padding(.top, 6)
                        .cascade(2, visible: appeared)
                    if model.selectedMode == .normal {
                        let recent = recentVisits
                        if !recent.isEmpty {
                            recents(recent)
                                .padding(.top, 6)
                                .cascade(3, visible: appeared)
                        }
                    }
                    privacyCard
                        .padding(.horizontal, 16)
                        .cascade(4, visible: appeared)
                }
                .padding(.bottom, 150)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .foregroundStyle(Theme.ink)
        }
        // The panes are dark glass over a dark scene in either appearance.
        .environment(\.colorScheme, .dark)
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

    // MARK: Backdrop

    /// The dusk scene with a breath of the space's hue, or (Page Colors)
    /// the drifting colours of the last page with a slow push-in, which
    /// stops drawing while the tab overview or search covers it.
    @ViewBuilder private var backdrop: some View {
        Group {
            if backdropChoice == PoyoluBackdrop.scene.rawValue {
                ZStack {
                    DuskScene()
                    LinearGradient(colors: [hue.opacity(0.35), .clear], startPoint: .topLeading, endPoint: .center)
                        .blendMode(.softLight)
                }
            } else {
                ZStack {
                    DriftBackground(image: model.anyPageSnapshot(), isActive: !isCovered, pushIn: true)
                    LinearGradient(colors: [hue.opacity(0.42), .clear], startPoint: .topLeading, endPoint: .center)
                        .blendMode(.softLight)
                    LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0),
                                           .init(color: .clear, location: 0.3),
                                           .init(color: .black.opacity(0.55), location: 0.78),
                                           .init(color: .black.opacity(0.82), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
        .animation(.easeInOut(duration: 0.8), value: model.spaces.currentID)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// Screens that cover the start page completely.
    private var isCovered: Bool {
        model.isShowingTabSwitcher || model.isShowingSearch
    }

    private var hue: Color {
        model.selectedMode == .private ? Theme.privateTint : model.spaces.current.color
    }

    private var placeName: String {
        model.selectedMode == .private ? "Private" : model.spaces.current.name
    }

    // MARK: Top

    /// The space you're in (tap for your tabs), Synced Tabs and Settings.
    private var topRow: some View {
        HStack(spacing: 10) {
            Button {
                model.showTabOverview()
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(LinearGradient(colors: [hue.opacity(0.75), hue], startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                        .frame(width: 20, height: 20)
                    Text(placeName)
                        .scaledFont(15, weight: .semibold, relativeTo: .subheadline)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .scaledFont(11, weight: .bold, relativeTo: .caption)
                        .foregroundStyle(Theme.inkSecondary)
                }
                .padding(.leading, 10)
                .padding(.trailing, 14)
                .frame(minHeight: 40)
                .contentShape(Capsule())
                .glassSurface(Capsule(), dark: true)
            }
            .buttonStyle(SinkButtonStyle())
            .accessibilityLabel("\(placeName) space")
            .accessibilityHint("Shows your tabs")
            Spacer()
            glassIconButton("laptopcomputer.and.iphone", "Synced Tabs", size: 40) { model.isShowingSyncedTabs = true }
            glassIconButton("gearshape", "Settings", size: 40) { model.isShowingSettings = true }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private func paneTitle(_ text: String) -> some View {
        Text(text)
            .scaledFont(17, weight: .semibold, relativeTo: .headline)
            .foregroundStyle(Theme.ink)
    }

    // MARK: Essentials

    /// Pinned sites as a grid of glossy tiles on one pane of glass.
    private var favourites: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                paneTitle("Essentials")
                Spacer()
                if !model.essentials.pins.isEmpty {
                    Button("Edit") { isManaging = true }
                        .scaledFont(14, weight: .medium, relativeTo: .subheadline)
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .padding(.leading, 4)
            .padding(.vertical, -8)
            if model.essentials.pins.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "pin")
                    Text("Pin a page from the \(Image(systemName: "ellipsis")) menu to keep it here.")
                }
                .scaledFont(14, relativeTo: .subheadline)
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 4)
                .padding(.bottom, 4)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 14) {
                    ForEach(Array(model.essentials.pins.enumerated()), id: \.element.id) { index, pin in
                        tile(pin, index: index)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false, dark: true)
        .padding(.horizontal, 16)
    }

    private func tile(_ pin: Pin, index: Int) -> some View {
        Button {
            model.open(pin)
        } label: {
            VStack(spacing: 7) {
                GlassTile(title: pin.title, url: pin.url, size: 56)
                Text(pin.title)
                    .scaledFont(12, weight: .medium, relativeTo: .caption)
                    .lineLimit(1)
                    .foregroundStyle(Theme.ink.opacity(0.9))
                    .frame(maxWidth: 76)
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

    // MARK: Recent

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

    /// Recent sites as glass cards, two to a row.
    private func recents(_ entries: [HistoryEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            paneTitle("Pick up where you left off")
                .padding(.horizontal, 6)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                      spacing: 12) {
                ForEach(entries) { entry in
                    RecentCard(entry: entry) { model.load(entry.url) }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: Privacy

    private var privacyCard: some View {
        let on = model.settings.contentBlocking
        let count = model.trackersBlockedInOpenTabs
        return HStack(spacing: 12) {
            Image(systemName: on ? "checkmark.shield" : "shield.slash")
                .scaledFont(20, relativeTo: .title3)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                if on {
                    Text(count == 1 ? "1 tracker blocked" : "\(count) trackers blocked")
                        .scaledFont(15, weight: .semibold, monospacedDigits: true, relativeTo: .subheadline)
                        .contentTransition(.numericText())
                    Text("In your open tabs")
                        .scaledFont(13, relativeTo: .footnote)
                        .foregroundStyle(Theme.inkSecondary)
                } else {
                    Text("Content blocking is off")
                        .scaledFont(15, weight: .semibold, relativeTo: .subheadline)
                    Text("Turn it on in Settings to block trackers.")
                        .scaledFont(13, relativeTo: .footnote)
                        .foregroundStyle(Theme.inkSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .glassSurface(RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false, dark: true)
        .accessibilityElement(children: .combine)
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

/// A recent site as a pane of glass: a band of the site's colour with its
/// initial, then its title and address.
private struct RecentCard: View {
    let entry: HistoryEntry
    let open: () -> Void

    private var title: String {
        entry.title.isEmpty ? AddressResolver.displayHost(for: entry.url) : entry.title
    }

    var body: some View {
        let tone = SiteMonogram.color(for: entry.url)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                LinearGradient(colors: [tone, tone.opacity(0.6), .black.opacity(0.5)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(alignment: .topTrailing) {
                        Text(SiteMonogram.letter(title: entry.title, url: entry.url))
                            .font(.system(size: 60, weight: .ultraLight))
                            .foregroundStyle(.white.opacity(0.3))
                            .padding(.trailing, 10)
                            .offset(y: -6)
                    }
                    .frame(height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                    .padding(5)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .scaledFont(15, weight: .semibold, relativeTo: .callout)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(AddressResolver.displayHost(for: entry.url))
                        .scaledFont(13, relativeTo: .footnote)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .padding(.top, 3)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            }
            .foregroundStyle(Theme.ink)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .glassSurface(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false, dark: true)
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel("\(title), \(AddressResolver.displayHost(for: entry.url))")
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
                    SheetDoneButton { dismiss() }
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
