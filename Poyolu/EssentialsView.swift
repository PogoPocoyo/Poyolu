import PoyoluCore
import SwiftUI

/// The start page: a clean top row under the status bar, a wide glass
/// search bar, your Spaces and Essentials as glass pills, then a grid of
/// tall cards showing how your open tabs and recent pages really look,
/// each with its title and site along the bottom.
struct EssentialsView: View {
    @Environment(BrowserModel.self) private var model
    @AppStorage(StartLayout.columnsKey) private var columnSetting = StartLayout.defaultColumns
    @State private var renaming: Pin?
    @State private var renameText = ""
    @State private var isManaging = false
    @State private var appeared = false

    private var isPrivate: Bool { model.selectedMode == .private }
    private var columns: Int { StartLayout.clamped(columnSetting) }

    var body: some View {
        ZStack {
            Theme.canvas
                .ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    topBar
                        .cascade(0, visible: appeared)
                    searchBar
                        .padding(.top, 14)
                        .cascade(1, visible: appeared)
                    spacesRow
                        .padding(.top, 14)
                        .cascade(2, visible: appeared)
                    if !model.essentials.pins.isEmpty {
                        essentialsRow
                            .padding(.top, 4)
                            .cascade(3, visible: appeared)
                    }
                    if isPrivate {
                        privateNotice
                            .padding(.horizontal, 16)
                            .padding(.top, 14)
                            .cascade(3, visible: appeared)
                    }
                    let openList = openItems
                    let recentList = recentItems(excluding: openList)
                    if !openList.isEmpty {
                        cardSection(isPrivate ? "Private tabs" : "Open tabs", items: openList, startIndex: 4)
                    }
                    if !recentList.isEmpty {
                        cardSection("Recent", items: recentList, startIndex: 4 + openList.count)
                    }
                    if openList.isEmpty && recentList.isEmpty {
                        emptyHint
                            .padding(.top, 40)
                            .cascade(4, visible: appeared)
                    }
                    privacyLine
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 24)
                        .padding(.top, 28)
                }
                .padding(.bottom, 120)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .animation(.poyoluMorph, value: columns)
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

    // MARK: Top

    private var topBar: some View {
        ZStack {
            HStack {
                Spacer()
                glassIconButton("gearshape", "Settings", size: 44) { model.isShowingSettings = true }
            }
            Button {
                model.showSection(isPrivate ? .privateTabs : .space(model.spaces.currentID))
            } label: {
                HStack(spacing: 5) {
                    if isPrivate {
                        Image(systemName: "eyeglasses")
                    }
                    Text(isPrivate ? "Private" : model.spaces.current.name)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .scaledFont(11, weight: .bold, relativeTo: .caption)
                        .opacity(0.6)
                }
                .scaledFont(17, weight: .semibold, relativeTo: .headline)
                .frame(minHeight: 44)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(SinkButtonStyle())
            .padding(.horizontal, 56)
            .accessibilityLabel("Open \(isPrivate ? "Private" : model.spaces.current.name)")
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var searchBar: some View {
        Button { model.focusAddressBar() } label: {
            HStack(spacing: 10) {
                Image(systemName: isPrivate ? "eyeglasses" : "magnifyingglass")
                    .scaledFont(17, weight: .semibold, relativeTo: .body)
                Text("Search or enter address")
                    .scaledFont(17, relativeTo: .body)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: 56)
            .contentShape(Capsule())
            .glassSurface(Capsule(), tint: isPrivate ? Theme.privateTint.opacity(0.4) : nil, dark: !isPrivate)
        }
        .buttonStyle(CardPressStyle())
        .padding(.horizontal, 16)
        .accessibilityLabel("Search or enter address")
    }

    // MARK: Spaces

    /// Each Space as a glass pill; tap to go to its page.
    private var spacesRow: some View {
        let counts = model.activeNormalTabs.reduce(into: [UUID: Int]()) { counts, tab in
            counts[model.spaces.spaceID(for: tab.id), default: 0] += 1
        }
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(model.spaces.spaces) { space in
                    spacePill(title: space.name, count: counts[space.id, default: 0],
                              current: !isPrivate && space.id == model.spaces.currentID) {
                        model.showSection(.space(space.id))
                    }
                }
                spacePill(title: "Private", symbol: "eyeglasses", count: model.tabs.tabs(in: .private).count,
                          current: isPrivate) {
                    model.showSection(.privateTabs)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func spacePill(title: String, symbol: String? = nil, count: Int, current: Bool,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let symbol {
                    Image(systemName: symbol).scaledFont(13, weight: .semibold, relativeTo: .caption)
                }
                Text(title)
                    .scaledFont(15, weight: .semibold, relativeTo: .subheadline)
                    .lineLimit(1)
                Text("\(count)")
                    .scaledFont(13, weight: .semibold, monospacedDigits: true, relativeTo: .footnote)
                    .foregroundStyle(current ? Theme.canvas.opacity(0.6) : Color.white.opacity(0.5))
            }
            .foregroundStyle(current ? Theme.canvas : Color.white)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background {
                if current { Capsule().fill(.white) }
            }
            .contentShape(Capsule())
            .glassSurface(Capsule(), dark: true)
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel("\(title), \(count) \(count == 1 ? "tab" : "tabs")")
    }

    // MARK: Essentials

    private var essentialsRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(model.essentials.pins.enumerated()), id: \.element.id) { index, pin in
                    chip(pin, index: index)
                }
                glassIconButton("pencil", "Edit Essentials", size: 40) { isManaging = true }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ pin: Pin, index: Int) -> some View {
        Button {
            model.open(pin)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "pin.fill")
                    .scaledFont(11, weight: .semibold, relativeTo: .caption2)
                    .opacity(0.6)
                Text(pin.title)
                    .scaledFont(14, weight: .semibold, relativeTo: .subheadline)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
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

    /// The Space's (or Private) open tabs with a page, newest first.
    private var openItems: [CardItem] {
        model.sectionTabs.reversed().compactMap { tab in
            guard let url = tab.url, tab.id != model.tabs.selectedID else { return nil }
            return CardItem(id: "t\(tab.id)", url: url, title: tab.displayTitle,
                            site: AddressResolver.displayHost(for: url), tabID: tab.id)
        }
    }

    /// Recently visited pages that aren't open already, one per site.
    private func recentItems(excluding open: [CardItem]) -> [CardItem] {
        guard !isPrivate else { return [] }
        var hosts = Set(open.map(\.site))
        var list: [CardItem] = []
        for entry in model.history.entries {
            let host = AddressResolver.displayHost(for: entry.url)
            guard hosts.insert(host).inserted else { continue }
            list.append(CardItem(id: "h\(entry.id)", url: entry.url,
                                 title: entry.title.isEmpty ? host : entry.title, site: host, tabID: nil))
            if list.count == columns * 4 { break }
        }
        return list
    }

    private func cardSection(_ title: String, items: [CardItem], startIndex: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .scaledFont(20, weight: .bold, relativeTo: .title3)
                Text("\(items.count)")
                    .scaledFont(15, weight: .semibold, monospacedDigits: true, relativeTo: .subheadline)
                    .foregroundStyle(.white.opacity(0.45))
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 20)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    PageCard(url: item.url, title: item.title, site: item.site,
                             snapshot: item.tabID.flatMap { model.webTab(for: $0)?.snapshot },
                             profileID: item.tabID == nil ? model.selectedTab?.profileID : item.tabID.flatMap { model.tabs.tab($0)?.profileID },
                             isPrivate: model.selectedMode == .private,
                             columns: columns,
                             close: item.tabID.map { id -> () -> Void in { withAnimation(.poyoluLand) { model.close(id) } } })
                        .onTapGesture { open(item) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { open(item) }
                        .contextMenu { cardMenu(item) }
                        .cascade(min(startIndex + index, 12), visible: appeared)
                        .transition(.condense)
                }
            }
            .padding(.horizontal, 12)
            .animation(.poyoluLand, value: items.map(\.id))
        }
        .padding(.top, 26)
    }

    @ViewBuilder private func cardMenu(_ item: CardItem) -> some View {
        Button { model.togglePin(url: item.url, title: item.title) } label: {
            if model.essentials.isPinned(item.url) {
                Label("Remove from Essentials", systemImage: "pin.slash")
            } else {
                Label("Pin to Essentials", systemImage: "pin")
            }
        }
        ShareLink(item: item.url) { Label("Share…", systemImage: "square.and.arrow.up") }
        if let id = item.tabID {
            Button(role: .destructive) {
                withAnimation(.poyoluLand) { model.close(id) }
            } label: {
                Label("Close Tab", systemImage: "xmark")
            }
        }
    }

    private func open(_ item: CardItem) {
        if let id = item.tabID {
            model.select(id)
        } else {
            model.load(item.url)
        }
    }

    private var emptyHint: some View {
        VStack(spacing: 6) {
            Text(isPrivate ? "Nothing here is kept after you close it." : "Where to next?")
                .scaledFont(20, weight: .bold, relativeTo: .title3)
            Text("Pages you visit appear here as cards.")
                .scaledFont(14, relativeTo: .subheadline)
                .foregroundStyle(.white.opacity(0.6))
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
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

/// A page on the start page's grid.
struct CardItem: Identifiable {
    let id: String
    let url: URL
    let title: String
    let site: String
    /// The open tab it stands for, if any (else a page from history).
    let tabID: UUID?
}

/// A page as a tall card: how it looks, with its title and site in white
/// along the bottom. Shared by the start page and the tab overview, so both
/// grids look and move alike.
struct PageCard: View {
    let url: URL?
    let title: String
    let site: String
    var snapshot: UIImage? = nil
    var profileID: UUID? = nil
    var isPrivate = false
    var columns: Int = 2
    var isSelected = false
    /// Shows a round glass close button when set.
    var close: (() -> Void)? = nil

    private var radius: CGFloat { columns == 1 ? 34 : (columns == 2 ? 26 : 20) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    var body: some View {
        Color.clear
            .aspectRatio(StartLayout.cardAspect, contentMode: .fit)
            .overlay {
                ZStack(alignment: .bottomLeading) {
                    PagePicture(url: url, snapshot: snapshot, profileID: profileID, isPrivate: isPrivate)
                    LinearGradient(stops: [.init(color: .clear, location: 0.45),
                                           .init(color: .black.opacity(0.82), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .scaledFont(columns == 1 ? 22 : (columns == 2 ? 15 : 13), weight: .bold,
                                        relativeTo: columns == 1 ? .title2 : .subheadline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(site)
                            .scaledFont(columns == 1 ? 15 : (columns == 2 ? 12 : 11), weight: .medium,
                                        relativeTo: .caption)
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(columns == 3 ? 10 : 14)
                }
            }
            .clipShape(shape)
            .contentShape(shape)
            .overlay {
                if isSelected {
                    shape.stroke(Color.white, lineWidth: 3)
                        .padding(-1.5)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let close {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .scaledFont(11, weight: .bold, relativeTo: .caption2)
                            .foregroundStyle(.white)
                            .glassCircle(30)
                            .padding(columns == 3 ? 5 : 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(SinkButtonStyle())
                    .accessibilityLabel("Close \(title)")
                }
            }
            .animation(.poyoluMorph, value: isSelected)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(title), \(site)")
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
                            SiteIcon(url: pin.url, size: 34)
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
