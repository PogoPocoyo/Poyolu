import PoyoluCore
import SwiftUI

/// The start page, laid out like a photo feed: round glass buttons and the
/// Space's name at the top, Essentials as pills, then the pages you were
/// reading as big photo cards (each led by the picture the page offers).
/// Recent visits and the Space's open tabs are a tap apart.
struct EssentialsView: View {
    @Environment(BrowserModel.self) private var model
    @State private var renaming: Pin?
    @State private var renameText = ""
    @State private var isManaging = false
    @State private var appeared = false
    @State private var feed: Feed = .recent

    enum Feed: String, CaseIterable, Identifiable {
        case recent
        case tabs

        var id: String { rawValue }
        var title: String { self == .recent ? "Recent" : "Open Tabs" }
    }

    private var isPrivate: Bool { model.selectedMode == .private }
    private var shownFeed: Feed { isPrivate ? .tabs : feed }

    var body: some View {
        ZStack {
            backdrop
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    topBar
                        .cascade(0, visible: appeared)
                    feedPicker
                        .padding(.top, 14)
                        .cascade(1, visible: appeared)
                    essentialsRow
                        .padding(.top, 8)
                        .cascade(2, visible: appeared)
                    if isPrivate {
                        privateNotice
                            .padding(.horizontal, 12)
                            .padding(.top, 18)
                            .cascade(3, visible: appeared)
                    }
                    cards
                        .padding(.top, 18)
                    privacyLine
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 24)
                        .padding(.top, 26)
                        .cascade(6, visible: appeared)
                }
                .padding(.bottom, 130)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .foregroundStyle(.white)
        }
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

    /// Charcoal, with a soft glow of the Space's colour rising behind the
    /// floating toolbar.
    private var backdrop: some View {
        ZStack(alignment: .bottom) {
            Theme.canvas
            Ellipse()
                .fill(hue.opacity(0.4))
                .frame(height: 280)
                .padding(.horizontal, -80)
                .offset(y: 150)
                .blur(radius: 70)
        }
        .animation(.poyoluFade, value: model.spaces.currentID)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private var hue: Color {
        isPrivate ? Theme.privateTint : model.spaces.current.color
    }

    // MARK: Top

    private var topBar: some View {
        ZStack {
            HStack {
                glassIconButton("laptopcomputer.and.iphone", "Synced Tabs", size: 44) { model.isShowingSyncedTabs = true }
                Spacer()
                glassIconButton("gearshape", "Settings", size: 44) { model.isShowingSettings = true }
            }
            spaceTitle
                .padding(.horizontal, 60)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    /// The Space's name; tap to move to another Space.
    @ViewBuilder private var spaceTitle: some View {
        if isPrivate {
            Label("Private", systemImage: "eyeglasses")
                .scaledFont(17, weight: .semibold, relativeTo: .headline)
                .frame(minHeight: 44)
        } else {
            Menu {
                ForEach(model.spaces.spaces) { space in
                    Button {
                        model.switchSpace(space.id)
                    } label: {
                        if space.id == model.spaces.currentID {
                            Label(space.name, systemImage: "checkmark")
                        } else {
                            Text(space.name)
                        }
                    }
                }
                Divider()
                Button { model.newTab(mode: .private) } label: {
                    Label("New Private Tab", systemImage: "eyeglasses")
                }
            } label: {
                HStack(spacing: 6) {
                    Text(model.spaces.current.name)
                        .scaledFont(17, weight: .semibold, relativeTo: .headline)
                        .lineLimit(1)
                        .contentTransition(.interpolate)
                    Image(systemName: "chevron.down")
                        .scaledFont(11, weight: .bold, relativeTo: .caption)
                        .opacity(0.8)
                }
                .foregroundStyle(.white)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .animation(.poyoluMorph, value: model.spaces.currentID)
            .accessibilityLabel("Space, \(model.spaces.current.name)")
        }
    }

    // MARK: Feed picker

    private var feedPicker: some View {
        HStack(spacing: 20) {
            if isPrivate {
                Text("Private Tabs")
                    .scaledFont(16, weight: .bold, relativeTo: .callout)
                    .frame(minHeight: 44)
            } else {
                ForEach(Feed.allCases) { kind in
                    let selected = shownFeed == kind
                    Button {
                        withAnimation(.poyoluMorph) { feed = kind }
                    } label: {
                        Text(kind.title)
                            .scaledFont(16, weight: selected ? .bold : .medium, relativeTo: .callout)
                            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.55))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Spacer(minLength: 0)
            if !model.essentials.pins.isEmpty {
                glassIconButton("pencil", "Edit Essentials", size: 38) { isManaging = true }
                    .transition(.condense)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 16)
        .sensoryFeedback(.selection, trigger: feed)
    }

    // MARK: Essentials

    @ViewBuilder private var essentialsRow: some View {
        if model.essentials.pins.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "pin")
                Text("Pin a page from the \(Image(systemName: "ellipsis")) menu to keep it here.")
            }
            .scaledFont(14, relativeTo: .subheadline)
            .foregroundStyle(.white.opacity(0.65))
            .padding(.horizontal, 20)
            .padding(.vertical, 6)
        } else {
            ScrollView(.horizontal) {
                GlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(Array(model.essentials.pins.enumerated()), id: \.element.id) { index, pin in
                            chip(pin, index: index)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func chip(_ pin: Pin, index: Int) -> some View {
        Button {
            model.open(pin)
        } label: {
            HStack(spacing: 8) {
                Text(SiteMonogram.letter(title: pin.title, url: pin.url))
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(SiteMonogram.color(for: pin.url).gradient))
                Text(pin.title)
                    .scaledFont(14, weight: .semibold, relativeTo: .subheadline)
                    .lineLimit(1)
            }
            .padding(.leading, 5)
            .padding(.trailing, 15)
            .frame(height: 44)
            .contentShape(Capsule())
            .glassSurface(Capsule(), dark: true)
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

    // MARK: Cards

    private var feedItems: [FeedItem] {
        switch shownFeed {
        case .recent:
            return recentVisits.map { entry in
                let host = AddressResolver.displayHost(for: entry.url)
                let when = entry.visitedAt.formatted(.relative(presentation: .named))
                return FeedItem(id: "h\(entry.id)", url: entry.url,
                                title: entry.title.isEmpty ? host : entry.title,
                                detail: "\(host) · \(when)", tabID: nil)
            }
        case .tabs:
            let pool = isPrivate ? model.tabs.tabs(in: .private) : model.tabsInSpace(model.spaces.currentID)
            return pool.reversed().compactMap { tab in
                guard let url = tab.url, tab.id != model.tabs.selectedID else { return nil }
                return FeedItem(id: "t\(tab.id)", url: url, title: tab.displayTitle,
                                detail: AddressResolver.displayHost(for: url), tabID: tab.id)
            }
        }
    }

    /// The last few distinct sites visited.
    private var recentVisits: [HistoryEntry] {
        guard !isPrivate else { return [] }
        var hosts = Set<String>()
        var list: [HistoryEntry] = []
        for entry in model.history.entries {
            guard hosts.insert(AddressResolver.displayHost(for: entry.url)).inserted else { continue }
            list.append(entry)
            if list.count == 8 { break }
        }
        return list
    }

    @ViewBuilder private var cards: some View {
        let items = feedItems
        Group {
            if items.isEmpty {
                greetingCard
                    .cascade(3, visible: appeared)
            } else {
                LazyVStack(spacing: 14) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        FeedCard(item: item, hero: index == 0,
                                 label: index == 0 ? (shownFeed == .recent ? "Continue reading" : "Open in this Space") : nil,
                                 snapshot: item.tabID.flatMap { model.webTab(for: $0)?.snapshot },
                                 isPinned: model.essentials.isPinned(item.url),
                                 open: { open(item) },
                                 togglePin: { model.togglePin(url: item.url, title: item.title) })
                            .cascade(min(index, 3) + 3, visible: appeared)
                            .scrollTransition(.interactive) { content, phase in
                                content
                                    .scaleEffect(phase.isIdentity ? 1 : 0.96)
                                    .opacity(phase.isIdentity ? 1 : 0.75)
                            }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .id(shownFeed)
        .transition(.condense)
        .animation(.poyoluMorph, value: items.map(\.id))
    }

    private func open(_ item: FeedItem) {
        if let id = item.tabID {
            model.select(id)
        } else {
            model.load(item.url)
        }
    }

    /// Shown before there's anything to pick up.
    private var greetingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer(minLength: 0)
            Text(greeting)
                .scaledFont(44, weight: .heavy, relativeTo: .largeTitle)
                .tracking(-1)
                .fixedSize(horizontal: false, vertical: true)
            Text(isPrivate ? "Nothing here is kept after you close it." : "Where to next?")
                .scaledFont(16, weight: .medium, relativeTo: .callout)
                .foregroundStyle(.white.opacity(0.75))
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 340, alignment: .bottomLeading)
        .background {
            LinearGradient(colors: [hue.opacity(0.85), hue.opacity(0.35), Color.black.opacity(0.6)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
        }
        .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "Good\nmorning."
        case 12..<18: "Good\nafternoon."
        case 18..<23: "Good\nevening."
        default: "Still up,\nnight owl?"
        }
    }

    // MARK: Privacy

    private var privacyLine: some View {
        let on = model.settings.contentBlocking
        let count = model.trackersBlockedInOpenTabs
        return HStack(spacing: 8) {
            Image(systemName: on ? "shield.lefthalf.filled" : "shield.slash")
                .foregroundStyle(on ? Theme.shieldGreen : Color.white.opacity(0.6))
            if on {
                Text("\(count)")
                    .scaledFont(14, weight: .bold, monospacedDigits: true, relativeTo: .footnote)
                    .contentTransition(.numericText())
                Text(count == 1 ? "tracker blocked in your open tabs" : "trackers blocked in your open tabs")
            } else {
                Text("Content blocking is off")
            }
        }
        .scaledFont(13, relativeTo: .footnote)
        .foregroundStyle(.white.opacity(0.65))
        .animation(.poyoluMorph, value: count)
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
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(RoundedRectangle(cornerRadius: 28, style: .continuous),
                      tint: Theme.privateTint.opacity(0.35), interactive: false)
    }
}

/// A page on the start page's feed.
struct FeedItem: Identifiable {
    let id: String
    let url: URL
    let title: String
    let detail: String
    /// The open tab it stands for, if any (else a page from history).
    let tabID: UUID?
}

/// A page as a big photo card: its picture full-bleed, the site and title
/// in bold white along the bottom, and a round glass pin button.
private struct FeedCard: View {
    let item: FeedItem
    let hero: Bool
    let label: String?
    let snapshot: UIImage?
    let isPinned: Bool
    let open: () -> Void
    let togglePin: () -> Void

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: hero ? 36 : 30, style: .continuous)
    }

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .bottomLeading) {
                PagePicture(url: item.url, title: item.title, snapshot: snapshot, letterSize: hero ? 150 : 100)
                LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0),
                                       .init(color: .clear, location: 0.28),
                                       .init(color: .clear, location: 0.42),
                                       .init(color: .black.opacity(0.78), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.detail)
                        .scaledFont(13, weight: .semibold, relativeTo: .footnote)
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                    Text(item.title)
                        .scaledFont(hero ? 30 : 22, weight: .heavy, relativeTo: hero ? .largeTitle : .title2)
                        .tracking(-0.4)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.white)
                }
                .padding(.leading, 22)
                .padding(.trailing, 84)
                .padding(.bottom, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: hero ? 440 : 250)
            .clipShape(shape)
            .contentShape(shape)
            .overlay(alignment: .topLeading) {
                if let label {
                    HStack(spacing: 6) {
                        Circle().fill(Color(red: 1, green: 0.84, blue: 0.63)).frame(width: 7, height: 7)
                        Text(label)
                    }
                    .scaledFont(13, weight: .semibold, relativeTo: .footnote)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .glassSurface(Capsule(), interactive: false, dark: true)
                    .padding(16)
                }
            }
        }
        .buttonStyle(CardPressStyle())
        .overlay(alignment: .bottomTrailing) {
            Button(action: togglePin) {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .scaledFont(18, weight: .semibold, relativeTo: .body)
                    .foregroundStyle(.white)
                    .symbolEffect(.bounce, value: isPinned)
                    .contentTransition(.symbolEffect(.replace))
                    .glassCircle(50)
            }
            .buttonStyle(SinkButtonStyle())
            .padding(14)
            .accessibilityLabel(isPinned ? "Remove from Essentials" : "Pin to Essentials")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title), \(item.detail)")
    }
}

/// Big cards give a little as they're pressed, less than a button.
struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(.poyoluPress, value: configuration.isPressed)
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
