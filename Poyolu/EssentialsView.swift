import PoyoluCore
import SwiftUI

/// The start page, shot like a film still: the last page's colours drift
/// full-bleed behind a large, quiet title, with favourites and a reel of
/// recent sites below. The title drifts and fades as you scroll.
struct EssentialsView: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming: Pin?
    @State private var renameText = ""
    @State private var isManaging = false
    @State private var appeared = false

    var body: some View {
        ZStack {
            backdrop
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    topRow
                        .cascade(0, visible: appeared)
                    hero
                    if model.selectedMode == .private {
                        privateNotice
                            .padding(.horizontal, 24)
                            .padding(.top, 26)
                            .cascade(3, visible: appeared)
                    }
                    favourites
                        .padding(.top, 34)
                        .cascade(4, visible: appeared)
                    if model.selectedMode == .normal {
                        let recent = recentVisits
                        if !recent.isEmpty {
                            reel(recent)
                                .padding(.top, 34)
                                .cascade(5, visible: appeared)
                        }
                    }
                    privacyLine
                        .padding(.horizontal, 24)
                        .padding(.top, 34)
                        .cascade(6, visible: appeared)
                }
                .padding(.bottom, 150)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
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

    // MARK: Backdrop

    /// Full-bleed drifting colour, graded in the space's hue, with a slow
    /// camera push-in, a vignette and a deep fade at the bottom. The push-in
    /// is drawn by the background's shader, and it stops drawing while the
    /// tab overview or search covers it.
    private var backdrop: some View {
        ZStack {
            DriftBackground(image: model.anyPageSnapshot(), isActive: !isCovered, pushIn: true)
            LinearGradient(colors: [hue.opacity(0.42), .clear], startPoint: .topLeading, endPoint: .center)
                .blendMode(.softLight)
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0),
                                   .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.45),
                                   .init(color: .black.opacity(0.55), location: 0.78),
                                   .init(color: .black.opacity(0.82), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.clear, .black.opacity(0.45)], center: .center, startRadius: 160, endRadius: 620)
        }
        .animation(.easeInOut(duration: 0.8), value: model.spaces.currentID)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// Screens that cover the start page completely.
    private var isCovered: Bool {
        model.isShowingTabSwitcher || model.isShowingSearch
    }

    // MARK: Top

    private var topRow: some View {
        HStack(spacing: 10) {
            Text(dateLine)
                .scaledFont(12, weight: .semibold, relativeTo: .caption)
                .tracking(2.2)
                .foregroundStyle(Theme.inkSecondary)
                .lineLimit(1)
            Spacer()
            GlassGroup(spacing: 0) {
                HStack(spacing: 10) {
                    glassIconButton("laptopcomputer.and.iphone", "Synced Tabs", size: 40) { model.isShowingSyncedTabs = true }
                    glassIconButton("gearshape", "Settings", size: 40) { model.isShowingSettings = true }
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 6)
    }

    private var dateLine: String {
        let date = Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)).uppercased()
        let place = model.selectedMode == .private ? "PRIVATE" : model.spaces.current.name.uppercased()
        return "\(date)  ·  \(place)"
    }

    // MARK: Hero

    /// The title sits low in a tall frame, like a title card, and lifts
    /// away and fades as the page scrolls.
    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer(minLength: 0)
            Text(greeting)
                .scaledFont(58, weight: .thin, relativeTo: .largeTitle)
                .tracking(-1.6)
                .lineSpacing(-6)
                .foregroundStyle(LinearGradient(colors: [Theme.ink, Theme.ink.opacity(0.72)],
                                                startPoint: .top, endPoint: .bottom))
                .fixedSize(horizontal: false, vertical: true)
                .cascade(1, visible: appeared)
            HStack(spacing: 12) {
                Capsule().fill(Theme.ink.opacity(0.7)).frame(width: 28, height: 1.5)
                Text(subtitle)
                    .scaledFont(15, weight: .regular, relativeTo: .subheadline)
                    .tracking(0.4)
                    .foregroundStyle(Theme.inkSecondary)
            }
            .cascade(2, visible: appeared)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerRelativeFrame(.vertical, alignment: .bottom) { height, _ in max(300, height * 0.5) }
        .visualEffect { content, proxy in
            let y = proxy.frame(in: .scrollView).minY
            return content
                .offset(y: y < 0 ? -y * 0.45 : 0)
                .opacity(y < 0 ? max(0, 1 + Double(y) / 320) : 1)
                .blur(radius: y < 0 ? min(12, -y / 30) : 0)
        }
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
        return "Where to next?"
    }

    private var hue: Color {
        model.selectedMode == .private ? Theme.privateTint : model.spaces.current.color
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .scaledFont(12, weight: .semibold, relativeTo: .caption)
            .textCase(.uppercase)
            .tracking(2)
            .foregroundStyle(Theme.inkSecondary)
    }

    // MARK: Essentials

    private var favourites: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                sectionLabel("Essentials")
                Spacer()
                if !model.essentials.pins.isEmpty {
                    Button("Edit") { isManaging = true }
                        .scaledFont(14, weight: .medium, relativeTo: .subheadline)
                        .foregroundStyle(Theme.inkSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, -10)
            if model.essentials.pins.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "pin")
                    Text("Pin a page from the \(Image(systemName: "ellipsis")) menu to keep it here.")
                }
                .scaledFont(14, relativeTo: .subheadline)
                .foregroundStyle(Theme.inkSecondary)
                .padding(.horizontal, 24)
            } else {
                ScrollView(.horizontal) {
                    // One glass container renders all the tiles' glass together.
                    GlassGroup(spacing: 0) {
                        HStack(alignment: .top, spacing: 18) {
                            ForEach(Array(model.essentials.pins.enumerated()), id: \.element.id) { index, pin in
                                tile(pin, index: index)
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func tile(_ pin: Pin, index: Int) -> some View {
        Button {
            model.open(pin)
        } label: {
            VStack(spacing: 8) {
                GlassMonogram(title: pin.title, url: pin.url, size: 62)
                Text(pin.title)
                    .scaledFont(11, weight: .medium, relativeTo: .caption2)
                    .lineLimit(1)
                    .foregroundStyle(Theme.ink.opacity(0.85))
                    .frame(width: 72)
            }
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

    // MARK: Reel

    /// The last few distinct sites visited.
    private var recentVisits: [HistoryEntry] {
        var hosts = Set<String>()
        var list: [HistoryEntry] = []
        for entry in model.history.entries {
            guard hosts.insert(AddressResolver.displayHost(for: entry.url)).inserted else { continue }
            list.append(entry)
            if list.count == 8 { break }
        }
        return list
    }

    /// Recent sites as tall poster cards that tilt as they slide by.
    private func reel(_ entries: [HistoryEntry]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionLabel("Pick up where you left off")
                .padding(.horizontal, 24)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(entries) { entry in
                        PosterCard(entry: entry) { model.load(entry.url) }
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .rotation3DEffect(.degrees(phase.value * -14), axis: (x: 0, y: 1, z: 0),
                                                      perspective: 0.6)
                                    .scaleEffect(1 - abs(phase.value) * 0.06)
                                    .opacity(1 - abs(phase.value) * 0.25)
                            }
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, 24)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Privacy

    private var privacyLine: some View {
        let on = model.settings.contentBlocking
        let count = model.trackersBlockedInOpenTabs
        return HStack(spacing: 10) {
            Image(systemName: on ? "shield.lefthalf.filled" : "shield.slash")
                .scaledFont(14, relativeTo: .subheadline)
            if on {
                Text("\(count)")
                    .scaledFont(15, weight: .semibold, monospacedDigits: true, relativeTo: .subheadline)
                    .contentTransition(.numericText())
                Text(count == 1 ? "tracker blocked in your open tabs" : "trackers blocked in your open tabs")
            } else {
                Text("Content blocking is off")
            }
        }
        .scaledFont(13, relativeTo: .footnote)
        .foregroundStyle(Theme.inkSecondary)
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

/// A recent site as a film poster: its colour graded to black, a huge thin
/// initial, and the title along the bottom.
private struct PosterCard: View {
    let entry: HistoryEntry
    let open: () -> Void

    private var title: String {
        entry.title.isEmpty ? AddressResolver.displayHost(for: entry.url) : entry.title
    }

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [SiteMonogram.color(for: entry.url), SiteMonogram.color(for: entry.url).opacity(0.35),
                                        .black.opacity(0.85)],
                               startPoint: .top, endPoint: .bottom)
                Text(SiteMonogram.letter(title: entry.title, url: entry.url))
                    .font(.system(size: 120, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.22))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .offset(x: 10, y: -14)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .scaledFont(16, weight: .medium, relativeTo: .callout)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(AddressResolver.displayHost(for: entry.url))
                        .scaledFont(11, weight: .semibold, relativeTo: .caption2)
                        .tracking(1)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                    Text(entry.visitedAt, style: .relative)
                        .scaledFont(11, relativeTo: .caption2)
                        .foregroundStyle(Theme.inkSecondary)
                        .lineLimit(1)
                }
                .padding(14)
            }
            .foregroundStyle(Theme.ink)
            .frame(width: 150, height: 210)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(.white.opacity(0.16), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.35), radius: 14, y: 10)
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
