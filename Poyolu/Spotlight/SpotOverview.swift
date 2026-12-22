import Observation
import PoyoluCore
import SwiftUI

/// The tab grid, as in Safari and the mockup: two columns of page cards
/// with the title under each, over the dimmed background.
/// Along the bottom: New Tab, the tab group menu and Done. Scroll up at the
/// top to show the Settings gear.
struct SpotOverview: View, Equatable {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(BrowserModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.poyoluLowPower) private var saving
    private var simpleMotion: Bool { reduceMotion || saving }
    let size: CGSize
    let insets: EdgeInsets
    let cardFrames: CardFrames
    /// The card the live page is flying into (or out of): drawn by the
    /// page itself until it lands.
    let hiddenCard: UUID?
    /// Called when that card moves, so the flying page follows it.
    let hiddenCardMoved: () -> Void
    /// Tells the main screen whether the group on show has any website
    /// tabs (an empty group shows the plain background, no page picture).
    let showsTabsChanged: (Bool) -> Void
    /// Tells the main screen which tab group is on show, so the background
    /// can take that group's colour.
    let shownGroupChanged: (UUID?) -> Void
    let open: (UUID, CGRect) -> Void
    let done: (TabSection) -> Void
    let newTab: (TabSection) -> Void
    let startPage: (TabSection) -> Void

    @AppStorage(TabOverviewLayout.key) private var layout: TabOverviewLayout = .grid
    @AppStorage(TabOverviewSize.key) private var overviewSize: TabOverviewSize = .standard
    @AppStorage(TabOverviewArrangement.sortKey) private var sort: OpenTabSort = .manual
    @AppStorage(TabOverviewArrangement.groupKey) private var groupByHost = false
    @AppStorage(TabOverviewArrangement.islandsKey) private var showIslands = true
    /// The grid and Island headers share one selection. A drag cannot
    /// coexist with a stale bulk selection, even after a Space change.
    private enum Interaction {
        case browsing
        case picking(Set<UUID>)
        case holding(CardLift)
    }
    @State private var interaction = Interaction.browsing
    private var selecting: Bool {
        if case .picking = interaction { return true }
        return false
    }
    private var picked: Set<UUID> {
        switch interaction {
        case .browsing: return []
        case .picking(let ids): return ids
        case .holding(let lift): return lift.selection?.ids ?? [lift.id]
        }
    }
    private var cardLift: CardLift? {
        get {
            if case .holding(let lift) = interaction { return lift }
            return nil
        }
        nonmutating set { interaction = newValue.map(Interaction.holding) ?? .browsing }
    }
    @State private var namingIsland = false
    @State private var editingIsland: UUID?
    @State private var islandName = ""
    @State private var pendingClose = Set<UUID>()
    @State private var undoNotice: UUID?
    @State private var spaceMenu: UUID?
    @State private var deleting: UUID?
    @State private var reviewing = false
    @State private var movingUndo = false
    @State private var moveNotice: UUID?
    private var showingMove: Bool { !isPrivate && movingUndo && model.moveCount > 0 }

    private var columnCount: Int { layout == .list ? 1 : overviewSize.gridColumns }
    private var canReorder: Bool {
        sort == .manual && !groupByHost && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @State private var shown: TabSection = .privateTabs
    @State private var groupsMenu = false
    @Namespace private var groupSpace
    @State private var pillOffset: CGFloat = 0
    @State private var groupPickerFrame: CGRect = .zero
    @State private var gearShown = false
    // A reveal changes the scroll inset. Never interpret its resulting geometry
    // changes (or momentum) as a second intentional pull in the same gesture.
    private enum SearchPull: Equatable { case idle, tracking, handled }
    @State private var searchPull: SearchPull = .idle
    private struct GridScrollSample: Equatable {
        let topInset: CGFloat
        let position: CGFloat
    }
    /// Pull down at the top of the grid for a search field that filters
    /// the tabs by title or address.
    @State private var query = ""
    @FocusState private var searching: Bool
    // Safari-style reordering: hold a card to lift it, drag it, and the
    // other cards slide aside live; let go and it settles in its new slot.
    // Hold and let go without moving for the card's menu.
    private struct CardLift {
        let id: UUID
        let section: TabSection
        let original: [UUID]
        let indices: [UUID: Int]
        let source: Int
        let slots: TabDragSlots
        let start: CGPoint
        let anchor: CGRect
        var target: Int
        let pointer: LiftPointer
        var pickupPoint: CGPoint?
        var hasMoved = false
        var hover: TabSection?
        var selection: TabLiftSelection?
    }
    private final class HitFrames {
        var cards: [UUID: CGRect] = [:]
    }
    @State private var hitFrames = HitFrames()
    private var previewSpace: UUID? { cardLift?.selection?.destination }
    private var highlightedSection: TabSection {
        previewSpace.map(TabSection.space) ?? shown
    }
    private var dragID: UUID? { cardLift?.id }
    private var dragHover: TabSection? { cardLift?.hover }
    private var reorderMotion: Animation? {
        simpleMotion ? nil : PoyoluMotion.resize
    }
    /// Where each group sits in the switcher, for dropping a lifted card on
    /// it. Not observed: only read while dragging.
    @State private var segmentFrames = SegmentFrames()
    /// The switcher's natural width, so it hugs its groups until they
    /// outgrow the bar and then scrolls.
    @State private var segmentsWidth: CGFloat = 0
    /// The group being renamed, and the name being typed.
    @State private var renaming: UUID?
    @State private var newName = ""
    /// The group being named was just made (the alert says New, not Rename).
    @State private var renamingNew = false
    @State private var menuTab: UUID?
    @State private var swipes = TabSwipes()

    /// The main screen redraws on every frame of a pinch; the grid only
    /// needs to when what it's given changes (the closures always point at
    /// the same screen). What it reads from the model still updates it.
    nonisolated static func == (lhs: SpotOverview, rhs: SpotOverview) -> Bool {
        lhs.size == rhs.size && lhs.insets == rhs.insets && lhs.hiddenCard == rhs.hiddenCard
            && lhs.cardFrames === rhs.cardFrames
    }

    private var W: CGFloat { size.width }
    private var H: CGFloat { size.height }
    private var rowY: CGFloat { H - max(insets.bottom, 12) - 48 }
    private var isPrivate: Bool { shown == .privateTabs }

    /// The group's website tabs. The start page is its own page, never a
    /// card in the grid.
    private var tabs: [TabRecord] {
        sectionTabs.filter { $0.url != nil }
    }

    private var sectionTabs: [TabRecord] {
        switch shown {
        case .space(let id): model.tabsInSpace(id)
        case .privateTabs: model.tabs.tabs(in: .private)
        }
    }

    /// The cards in the grid: the group's tabs less the pinned ones, or
    /// every tab that matches the search.
    private var gridTabs: [TabRecord] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        if isPrivate && model.isPrivateLocked { return tabs }
        if !needle.isEmpty {
            let pool = isPrivate ? model.tabs.tabs(in: .private) : model.activeNormalTabs
            return pool.filter { $0.url != nil }.filter {
                $0.displayTitle.localizedCaseInsensitiveContains(needle)
                    || ($0.url?.absoluteString.localizedCaseInsensitiveContains(needle) ?? false)
            }
        }
        if isPrivate { return tabs }
        let pinned = Set(model.pinnedTabIDs)
        return tabs.filter { !pinned.contains($0.id) }
    }

    private var showsPinned: Bool {
        !selecting && !isPrivate && query.isEmpty && !model.pinnedTabs.isEmpty
    }

    private var searchShown: Bool { gearShown || searching || !query.isEmpty }

    private var currentSection: TabSection {
        model.selectedMode == .private ? .privateTabs : .space(model.spaces.currentID)
    }

    private var switcherLayers: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(isPrivate ? 0.7 : 0.28)
                .frame(width: W, height: H)
                .onTapGesture { if groupsMenu { withAnimation(Spot.motion) { groupsMenu = false } } }
            grid(list: gridTabs, islands: visibleIslands)
                .opacity(previewSpace == nil ? 1 : 0)
                .accessibilityHidden(previewSpace != nil)
            if let target = previewSpace {
                let pinned = Set(model.pinnedTabIDs)
                grid(list: model.tabsInSpace(target).filter { $0.url != nil && !pinned.contains($0.id) },
                     islands: showIslands ? model.spaces.islands(in: target) : [])
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            liftedCard
            if !selecting {
                searchField
                gear
            }
            if groupsMenu { groupsPanel }
            if let id = menuTab, let tab = model.tabs.tab(id), let frame = cardFrames[id] {
                Color.black.opacity(0.001)
                    .frame(width: W, height: H)
                    .onTapGesture { withAnimation(Spot.motion) { menuTab = nil } }
                cardMenuPanel(tab, card: frame)
            }
            if selecting {
                selectionBar
            } else {
                bottomBar
                if (showingMove || (undoNotice != nil && undoCount > 0)) && !groupsMenu && menuTab == nil {
                    undoBar
                }
            }
            if let id = spaceMenu, let space = model.spaces.space(id) {
                spaceActions(space)
            }
        }
        .frame(width: W, height: H)
        .overlay {
            if cardLift != nil {
                LiftTapSurface(tapped: secondaryTap)
                    .frame(width: W, height: H)
                    .accessibilityHidden(true)
            }
        }
    }

    private var spaceDialogs: some View {
        switcherLayers
        .sheet(isPresented: $reviewing) {
            if case .space(let id) = shown {
                TabReviewSheet(space: id) { ids, days, archive in
                    model.reviewClose(ids, in: id, days: days, archive: archive)
                    movingUndo = false
                    undoNotice = UUID()
                }
            }
        }
        .confirmationDialog("Delete Space and move its contents?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting) { source in
            ForEach(model.spaces.spaces.filter { $0.id != source }) { item in
                Button("Move to " + groupName(item) + " and Delete Space", role: .destructive) {
                    model.removeSpace(source, relocatingTo: item.id)
                    selectGroup(.space(item.id))
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { source in
            Text("Choose a destination for all \(model.tabsInSpace(source).count) tabs, islands, archived pages, bookmarks and folders. No pages will be closed.")
        }
        .onChange(of: moveNotice) { _, token in movingUndo = token != nil }
        .onChange(of: model.isShowingTabSwitcher) { _, _ in spaceMenu = nil; movingUndo = false }

    }

    private var editingDialogs: some View {
        spaceDialogs
        .alert(renamingNew ? "New Tab Group" : "Rename Tab Group", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
                .textInputAutocapitalization(.words)
            Button(renamingNew ? "Save" : "Rename") {
                if let id = renaming { model.spaces.rename(id, to: newName) }
                renaming = nil
            }
            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert(editingIsland == nil ? "New Island" : "Rename Island", isPresented: $namingIsland) {
            TextField("Island name", text: $islandName).textInputAutocapitalization(.words)
            Button("Save") { saveIsland() }
                .disabled(islandName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { editingIsland = nil }
        }
    }

    private var closeConfirmation: some View {
        editingDialogs
        .confirmationDialog("Close selected tabs?", isPresented: Binding<Bool>(
            get: { !pendingClose.isEmpty }, set: { if !$0 { pendingClose = [] } }
        ), titleVisibility: .visible, presenting: pendingClose.isEmpty ? nil : pendingClose) { (ids: Set<UUID>) in
            Button("Close \(ids.count) " + (ids.count == 1 ? "Tab" : "Tabs"), role: .destructive) {
                closePicked(ids)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(isPrivate ? "Private tabs cannot be recovered." : "Undo restores pages and their order. Unsaved form edits may be lost.")
        }
    }

    var body: some View {
        closeConfirmation
        .onChange(of: model.isShowingTabSwitcher) { _, showing in
            resetSelection()
            undoNotice = nil
            if !showing {
                cancelInteractions()
                shown = currentSection
                groupsMenu = false
                menuTab = nil
                query = ""
                gearShown = false
                searching = false
            }
            if showing {
                shown = model.overviewSection ?? currentSection
                groupsMenu = false
                pillOffset = 0
                gearShown = false
                query = ""
                searching = false
            }
        }
        .onChange(of: model.profiles.preferredID) { _, _ in
            movingUndo = false; spaceMenu = nil; deleting = nil; reviewing = false
            cancelLift()
            resetSelection()
            undoNotice = nil
            shown = currentSection
            query = ""
            searching = false
            groupsMenu = false
            pillOffset = 0
        }
        .onAppear { shown = currentSection }
        .onChange(of: currentSection) { _, section in
            if !model.isShowingTabSwitcher { shown = section }
        }
        .onChange(of: model.selectedWebTab?.isPinching) { _, active in
            if active == true {
                cancelInteractions()
                shown = currentSection
                query = ""
                gearShown = false
                groupsMenu = false
            }
        }
        .onDisappear { cancelInteractions() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { cancelInteractions() } }
        .onChange(of: showIslands) { _, _ in cancelLift() }
        .onChange(of: size) { _, _ in cancelLift() }
        .onChange(of: overviewSize) { _, _ in cancelLift() }
        .onChange(of: layout) { _, _ in cancelLift() }
        .onChange(of: canReorder) { _, _ in cancelLift() }
        .onChange(of: model.tabs.tabs.count) { _, _ in
            if let lift = cardLift, lift.selection != nil, !picked.isSubset(of: availableIDs) { cancelLift() }
            if selecting { interaction = .picking(picked.intersection(availableIDs)) }
            if let menuTab, model.tabs.tab(menuTab) == nil { self.menuTab = nil }
        }
        .onChange(of: model.isPrivateLocked) { _, locked in
            if locked && isPrivate { cancelLift(); resetSelection(); query = ""; searching = false; menuTab = nil }
        }
        .onChange(of: tabs.isEmpty, initial: true) { _, empty in showsTabsChanged(!empty) }
        .onChange(of: shown, initial: true) { _, section in
            resetSelection()
            undoNotice = nil
            if cardLift?.section != section { cancelLift() }
            if case .space(let id) = section { shownGroupChanged(id) } else { shownGroupChanged(nil) }
        }
    }

    /// Notes where a card is. Only the card the page is flying to makes
    /// the main screen redraw.
    private func record(_ frame: CGRect, for id: UUID) {
        guard cardFrames[id] != frame else { return }
        cardFrames[id] = frame
        if id == hiddenCard { hiddenCardMoved() }
    }

    // MARK: Islands and bulk actions

    private var visibleIslands: [TabIsland] {
        guard showIslands, query.trimmingCharacters(in: .whitespaces).isEmpty,
              case .space(let id) = shown else { return [] }
        return model.spaces.islands(in: id)
    }

    private var availableIDs: Set<UUID> {
        switch shown {
        case .space(let id): return model.selectableTabs(in: id)
        case .privateTabs: return model.isPrivateLocked ? [] : Set(tabs.map(\.id))
        }
    }

    private var undoCount: Int {
        if case .space(let space) = shown { return model.undoCount(in: space) }
        return 0
    }

    private func beginSelection(_ initial: Set<UUID> = []) {
        cancelLift()
        query = ""
        searching = false
        gearShown = false
        menuTab = nil
        groupsMenu = false
        undoNotice = nil
        interaction = .picking(initial.intersection(availableIDs))
    }

    private func resetSelection() {
        interaction = .browsing
        namingIsland = false
        editingIsland = nil
        pendingClose = []
    }

    private func togglePicked(_ ids: Set<UUID>) {
        let valid = ids.intersection(availableIDs)
        interaction = .picking(valid.isSubset(of: picked) ? picked.subtracting(valid) : picked.union(valid))
    }

    private func requestName(_ island: TabIsland? = nil) {
        editingIsland = island?.id
        islandName = island?.name ?? ""
        namingIsland = true
    }

    private func saveIsland() {
        guard case .space(let space) = shown else { return }
        if let editingIsland {
            model.spaces.renameIsland(editingIsland, to: islandName)
        } else {
            model.groupTabs(picked, in: space, name: islandName)
            showIslands = true
        }
        resetSelection()
    }

    private func movePicked(_ ids: Set<UUID>, to destination: UUID) {
        guard case .space(let source) = shown else { return }
        guard model.moveTabs(ids, from: source, to: destination) else { return }
        moveNotice = UUID()
        resetSelection()
    }

    private func closePicked(_ ids: Set<UUID>) {
        let valid = ids.intersection(availableIDs)
        guard !valid.isEmpty else { resetSelection(); return }
        resetSelection()
        switch shown {
        case .privateTabs: model.closePrivateSelection(valid)
        case .space(let space):
            model.closeTabs(valid, in: space)
            movingUndo = false
            undoNotice = UUID()
        }
    }

    private func undoTabs() {
        if showingMove {
            movingUndo = false
            if let source = model.undoMove() { shown = .space(source) }
            return
        }
        guard case .space(let space) = shown else { return }
        undoNotice = nil
        model.undoClose(in: space)
    }

    private var undoBar: some View {
        HStack(spacing: 14) {
            Text(showingMove ? "\(model.moveCount) moved" :
                 "\(undoCount) " + (model.canUndoArchive ? "archived" : (undoCount == 1 ? "tab closed" : "tabs closed")))
                .font(.subheadline.weight(.medium))
            Spacer(minLength: 4)
            Button(action: undoTabs) {
                Label("Undo", systemImage: "arrow.uturn.backward").font(.subheadline.bold())
                    .frame(minHeight: 44)
            }
            Button { undoNotice = nil; movingUndo = false } label: {
                Image(systemName: "xmark").frame(width: 36, height: 44)
            }.accessibilityLabel("Dismiss")
        }
        .buttonStyle(.plain)
        .padding(.leading, 18).padding(.trailing, 6)
        .frame(width: max(1, min(386, W - 32)), height: 50)
        .spotDarkGlass(Capsule())
        .position(x: W / 2, y: rowY - 38)
        .transition(.opacity)
        .task(id: showingMove ? moveNotice : undoNotice) {
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            withAnimation(PoyoluMotion.fade) { undoNotice = nil; movingUndo = false }
        }
    }

    @ViewBuilder private func moveMenu(_ ids: Set<UUID>) -> some View {
        if case .space(let space) = shown, model.spaces.spaces.count > 1 {
            Menu {
                ForEach(model.spaces.spaces) { destination in
                    if destination.id != space {
                        Button(groupName(destination)) { movePicked(ids, to: destination.id) }
                    }
                }
            } label: {
                Label("Move to Group", systemImage: "folder")
            }
        }
    }

    private func islandHeader(_ island: TabIsland) -> some View {
        let count = island.members.count
        let chosen = picked.intersection(island.members).count
        return HStack(spacing: 4) {
            Button {
                withAnimation(simpleMotion ? nil : PoyoluMotion.rearrange) {
                    model.spaces.toggleIsland(island.id)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .rotationEffect(.degrees(island.collapsed ? 0 : 90))
                    Image(systemName: "square.stack.3d.up.fill").font(.subheadline)
                    Text(island.name).font(.headline).lineLimit(1)
                    Text(selecting || cardLift != nil ? "\(chosen)/\(count)" : "\(count)")
                        .font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.white.opacity(0.16), in: Capsule())
                    Spacer(minLength: 0)
                }
                .padding(.leading, PoyoluSpacing.row).frame(minHeight: PoyoluSpacing.rowHeight)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(island.name), \(count) tabs")
            .accessibilityValue(island.collapsed ? "Collapsed" : "Expanded")
            .accessibilityHint(island.collapsed ? "Expand island" : "Collapse island")
            if selecting {
                Button { togglePicked(island.members) } label: {
                    Image(systemName: chosen == count ? "checkmark.circle.fill" :
                            (chosen > 0 ? "minus.circle.fill" : "circle"))
                        .font(.title3).frame(width: 46, height: 46)
                }
                .accessibilityLabel(chosen == count ? "Deselect island" : "Select island")
            } else {
                Menu {
                    Button { beginSelection(island.members) } label: {
                        Label("Select Island", systemImage: "checkmark.circle")
                    }
                    Button { requestName(island) } label: { Label("Rename", systemImage: "pencil") }
                    moveMenu(island.members)
                    Button { model.spaces.ungroup(island.members, in: island.spaceID) } label: {
                        Label("Ungroup", systemImage: "rectangle.3.group")
                    }
                    Divider()
                    Button(role: .destructive) { pendingClose = island.members } label: {
                        Label("Close Island", systemImage: "xmark")
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.headline).frame(width: 46, height: 46)
                }
                .accessibilityLabel("Actions for \(island.name)")
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .frame(width: max(1, W - 32))
        .spotDarkGlass(RoundedRectangle(cornerRadius: PoyoluSpacing.controlRadius, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("spot")) } action: { frame in
            if island.collapsed, let id = model.tabs.selectedID, island.members.contains(id) {
                record(frame, for: id)
            }
        }
    }

    @ViewBuilder private var islandActions: some View {
        if case .space(let space) = shown {
            Menu {
                Button { requestName() } label: {
                    Label("New Island", systemImage: "plus")
                }
                let islands = model.spaces.islands(in: space)
                if !islands.isEmpty {
                    Section("Add to Island") {
                        ForEach(islands) { island in
                            Button(island.name) {
                                model.groupTabs(picked, in: space, name: island.name, addingTo: island.id)
                                showIslands = true
                                resetSelection()
                            }
                        }
                    }
                    if islands.contains(where: { !$0.members.isDisjoint(with: picked) }) {
                        Button {
                            model.spaces.ungroup(picked, in: space)
                            resetSelection()
                        } label: { Label("Remove from Island", systemImage: "minus.circle") }
                    }
                }
            } label: {
                Label("Island", systemImage: "square.stack.3d.up").frame(width: 44, height: 46)
            }
            moveMenu(picked).frame(minWidth: 44, minHeight: 46)
        }
    }

    private var selectionBar: some View {
        let ids = availableIDs
        let count = picked.intersection(ids).count
        let all = count == ids.count && count > 0
        return HStack(spacing: 0) {
            Button { interaction = .picking(all ? [] : ids) } label: {
                Image(systemName: all ? "checkmark.circle.fill" : "circle.dashed")
                    .frame(width: 44, height: 48)
            }
            .accessibilityLabel(all ? "Deselect all" : "Select all")
            Text("\(count)").monospacedDigit().fontWeight(.bold).lineLimit(1)
                .accessibilityLabel("\(count) selected")
            Spacer(minLength: 2)
            HStack(spacing: 0) {
                islandActions
                Button(role: .destructive) { pendingClose = picked.intersection(ids) } label: {
                    Label("Close selected tabs", systemImage: "trash")
                        .foregroundStyle(Color(red: 1, green: 0.5, blue: 0.47)).frame(width: 44, height: 46)
                }
            }
            .labelStyle(.iconOnly)
            .disabled(count == 0)
            .opacity(count == 0 ? 0.4 : 1)
            Spacer(minLength: 2)
            Button("Done") { resetSelection() }.font(.subheadline.bold()).frame(minHeight: 46)
                .padding(.trailing, 15)
        }
        .font(.system(size: 18, weight: .medium))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .frame(width: max(1, min(W - 24, 420)), height: 52)
        .spotDarkGlass(Capsule())
        .position(x: W / 2, y: rowY + 23)
    }

    // MARK: Grid

    private func grid(list: [TabRecord], islands: [TabIsland]) -> some View {
        let cardWidth = tabCardWidth
        let sorted = TabArrangement.arrange(list, sort: sort, groupByHost: false).first?.tabs ?? []
        let partition = TabIslandLayout(tabs: sorted, islands: islands)
        let groups = TabArrangement.arrange(partition.loose, sort: .manual, groupByHost: groupByHost)
        let columns = Array(repeating: GridItem(.fixed(cardWidth), spacing: 14), count: columnCount)
        return ScrollView {
            if showsPinned { pinnedRow }
            if model.isPrivateLocked && isPrivate && !list.isEmpty {
                PrivateLockView()
                    .frame(height: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .padding(.top, 120)
            } else if list.isEmpty && !query.isEmpty {
                Text("No tabs match “\(query)”")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 160)
                    .frame(width: W - 32)
            } else if list.isEmpty && !showsPinned {
                emptyState
            } else {
                if !partition.sections.isEmpty {
                    LazyVStack(spacing: 14) {
                        ForEach(partition.sections) { item in
                            islandHeader(item.island)
                            if !item.island.collapsed {
                                LazyVGrid(columns: columns, spacing: 16) {
                                    tabCards(item.tabs, width: cardWidth)
                                }
                                .transition(.opacity)
                            }
                        }
                        if !partition.loose.isEmpty && !groupByHost {
                            Text("Other Tabs")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.75))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                    .padding(.bottom, 12)
                }
                LazyVGrid(columns: columns, spacing: 16) {
                    if groupByHost {
                        ForEach(groups) { group in
                            Section {
                                tabCards(group.tabs, width: cardWidth)
                            } header: {
                                Text(group.host ?? "")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .accessibilityAddTraits(.isHeader)
                            }
                        }
                    } else {
                        tabCards(groups.first?.tabs ?? [], width: cardWidth)
                    }
                }
                .animation(simpleMotion ? nil : PoyoluMotion.resize, value: list.map(\.id))
            }
        }
        .contentMargins(.top, insets.top + (searchShown ? 68 : 17), for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .contentMargins(.bottom, 130, for: .scrollContent)
        .scrollDisabled(dragID != nil || model.selectedWebTab?.isPinching == true)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.always)
        .onScrollPhaseChange { _, phase in
            searchPull = phase == .interacting ? .tracking : .idle
        }
        .onScrollGeometryChange(for: GridScrollSample.self) { geometry in
            GridScrollSample(topInset: geometry.contentInsets.top,
                             position: geometry.contentOffset.y + geometry.contentInsets.top)
        } action: { old, new in
            guard !selecting, dragID == nil, searchPull == .tracking, abs(new.topInset - old.topInset) < 0.5 else { return }
            let reveal = !gearShown && (new.position < -24 ||
                (new.position < 40 && new.position < old.position - 4))
            let hide = gearShown && new.position > old.position + 4
            guard reveal || hide else { return }
            searchPull = .handled
            withAnimation(Spot.motion) { gearShown = reveal }
        }
        .frame(width: W, height: H)
    }

    private func cardTransition(_ id: UUID) -> AnyTransition {
        // The gesture already faded this card offscreen. A second removal
        // transition must not bring it back as its swipe state is released.
        if swipes.exiting(id) { return .identity }
        return simpleMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity)
    }

    private func tabCards(_ tabs: [TabRecord], width: CGFloat) -> some View {
        ForEach(tabs, id: \.id) { tab in
            card(tab, width: width)
                .zIndex(menuTab == tab.id ? 10 : 0)
                .transition(cardTransition(tab.id))
        }
    }

    private var tabCardWidth: CGFloat {
        max(1, (W - 32 - 14 * CGFloat(columnCount - 1)) / CGFloat(columnCount))
    }

    @ViewBuilder private func card(_ tab: TabRecord, width: CGFloat) -> some View {
        if selecting {
            Button { togglePicked([tab.id]) } label: {
                cardContent(tab, width: width).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab.displayTitle)
            .accessibilityAddTraits(picked.contains(tab.id) ? .isSelected : [])
        } else {
            interactiveCard(tab, width: width)
        }
    }

    private func interactiveCard(_ tab: TabRecord, width: CGFloat) -> some View {
        cardContent(tab, width: width)
            .scaleEffect(menuTab == tab.id ? 1.04 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("spot")) } action: { frame in
                hitFrames.cards[tab.id] = frame
            }
            .offset(previewShift(for: tab.id))
            // Only the hit slot stays mounted. The overlay owns the pixels
            // immediately, without a second cross-fading copy.
            .modifier(LiftSlot(held: cardLift != nil && picked.contains(tab.id)))
            .onDisappear {
                hitFrames.cards[tab.id] = nil
                if swipes.active == tab.id { swipes.end(tab.id) }
            }
            .offset(x: swipes.offset(tab.id))
            .opacity(swipes.exiting(tab.id) ? 0 : max(0, 1.0 - Double(abs(swipes.offset(tab.id)) / max(1, W * 0.8))))
            .contentShape(Rectangle())
            .onTapGesture {
                if dragID == nil, let frame = cardFrames[tab.id] { open(tab.id, frame) }
            }
            .gesture(liftGesture(tab))
            .gesture(swipeGesture(tab, width: width))
            .allowsHitTesting(!swipes.exiting(tab.id))
            .accessibilityElement(children: .contain)
            .accessibilityActions {
                Button(model.pinnedTabIDs.contains(tab.id) ? "Unpin Tab" : "Pin Tab") { model.togglePinned(tab.id) }
                Button("Close Tab") { closeTab(tab.id) }
            }
    }

    private func cardContent(_ tab: TabRecord, width: CGFloat, lifted: Bool = false) -> some View {
        let selected: Bool
        if selecting {
            selected = picked.contains(tab.id)
        } else if cardLift != nil {
            selected = lifted
        } else {
            selected = tab.id == model.tabs.selectedID
        }
        let rowHeight = overviewSize.listRowHeight
        return Group {
            if layout == .list {
                HStack(spacing: 12) {
                    preview(tab, selected: selected, radius: 10, recordsFrame: !lifted)
                        .frame(width: rowHeight - 10, height: rowHeight - 16)
                    VStack(alignment: .leading, spacing: 3) {
                        tabTitle(tab)
                        Text(AddressResolver.displayHost(for: tab.url))
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !lifted { closeButton(tab) }
                }
                .padding(.horizontal, 8)
                .frame(width: width, height: rowHeight)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
            } else {
                VStack(spacing: 0) {
                    preview(tab, selected: selected, radius: overviewSize == .compact ? 16 : 22, recordsFrame: !lifted)
                        .overlay(alignment: .topTrailing) { if !lifted { closeButton(tab) } }
                    .frame(width: width, height: overviewSize == .large ? min(width * 1.08, H * 0.62) : min(width * 1.46, H * 0.64))
                    tabTitle(tab)
                        .padding(.horizontal, 4)
                        .frame(height: 28, alignment: .bottom)
                }
            }
        }
    }

    private func preview(_ tab: TabRecord, selected: Bool, radius: CGFloat, recordsFrame: Bool) -> some View {
        GeometryReader { proxy in
            let live = model.webTab(for: tab.id)?.snapshot
            ZStack(alignment: .top) {
                Spot.pageBackground
                PagePicture(url: live == nil ? tab.url : nil, snapshot: live,
                            profileID: tab.profileID, isPrivate: tab.isPrivate)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: .black.opacity(layout == .list || simpleMotion ? 0 : 0.24), radius: 7, y: 5)
            .opacity(hiddenCard == tab.id ? 0 : 1)
            .overlay {
                TabFocusRing(visible: selected && hiddenCard != tab.id, radius: radius + 4.5)
                    .padding(-4.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .onAppear { if recordsFrame { record(proxy.frame(in: .named("spot")), for: tab.id) } }
            .onChange(of: proxy.frame(in: .named("spot"))) { _, frame in
                if recordsFrame { record(frame, for: tab.id) }
            }
        }
    }

    @ViewBuilder private func closeButton(_ tab: TabRecord) -> some View {
        if selecting {
            Image(systemName: picked.contains(tab.id) ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(picked.contains(tab.id) ? Color.black : Color.white, Color.accentColor)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.54), in: Circle())
                .padding(7)
        } else {
            singleCloseButton(tab)
        }
    }

    private func singleCloseButton(_ tab: TabRecord) -> some View {
        Button {
            closeTab(tab.id)
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.60), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                .padding(7)
                .contentShape(Rectangle())
        }
        .buttonStyle(SinkButtonStyle())
        .accessibilityLabel("Close \(tab.displayTitle)")
        .opacity(hiddenCard == tab.id ? 0 : 1)
        .transaction(value: hiddenCard == tab.id) { transaction in
            transaction.disablesAnimations = false
            transaction.animation = .easeOut(duration: 0.22)
        }
    }

    private func profileLabel(_ tab: TabRecord) -> String? {
        guard !tab.isPrivate, model.profiles.hasAdditionalProfiles else { return nil }
        return model.profiles.label(for: tab.profileID)
    }

    private func tabTitle(_ tab: TabRecord) -> some View {
        let label = !isPrivate && !query.isEmpty ? model.spaces.space(model.spaces.spaceID(for: tab.id))?.name : nil
        return Text((label.map { $0 + " · " } ?? "") + tab.displayTitle)
            .font(.subheadline.weight(.medium))
            .lineLimit(1).truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: layout == .list ? .leading : .center)
    }

    /// Closes a tab. Once only start pages are left, the grid gives way to
    /// the start page itself, as closing every tab in Safari does.
    private func closeTab(_ id: UUID) {
        guard let closing = model.tabs.tab(id) else { return }
        if closing.isPrivate {
            withAnimation(simpleMotion ? nil : Spot.motion) {
                model.close(id)
                // The grid may be showing Incognito while a normal tab is
                // selected underneath it. Stay in the section being closed.
                if isPrivate && tabs.isEmpty && model.isShowingTabSwitcher { model.showPrivateStartPage() }
            }
            return
        }
        withAnimation(simpleMotion ? nil : .easeOut(duration: 0.26)) { model.close(id) }
        guard !isPrivate, model.isShowingTabSwitcher, tabs.isEmpty else { return }
        // No website tabs left in this group: back to the start page.
        if let blank = sectionTabs.first(where: { $0.url == nil }) {
            if blank.id != model.tabs.selectedID { model.select(blank.id) }
        } else {
            model.newTab(mode: .normal, focus: false)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            withAnimation(Spot.motion) { model.isShowingTabSwitcher = false }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: isPrivate ? "lock" : "square.on.square")
                .font(.system(size: 34, weight: .regular))
            Text(isPrivate ? "Private Browsing" : "No tabs in this group")
                .font(.system(size: 22, weight: .bold))
            Text(isPrivate
                 ? "Poyolu won’t remember the pages you visit, your searches or what you fill in once you close these tabs."
                 : "Press + to open a new tab here.")
                .font(.system(size: 15))
                .lineSpacing(3)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.top, 180)
        .frame(width: W - 32)
    }

    // MARK: Top

    private var gear: some View {
        SpotCircleButton(symbol: "gearshape", label: "Settings", size: 44, iconSize: 20) {
            withAnimation(Spot.motion) { model.isShowingSettings = true }
        }
        .place(CGRect(x: W - 64, y: insets.top + 7, width: 44, height: 44))
        .opacity(gearShown ? 1 : 0)
        .offset(y: gearShown ? 0 : -70)
        .allowsHitTesting(gearShown)
        .accessibilityHidden(!gearShown)
    }

    // MARK: Bottom

    private func groupName(_ space: SpaceStore.Space) -> String {
        let name = space.name.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { return name }
        let count = model.tabsInSpace(space.id).count
        return "\(count) Tab\(count == 1 ? "" : "s")"
    }

    private var bottomBar: some View {
        ZStack(alignment: .topLeading) {
            SpotCircleButton(symbol: "plus", label: isPrivate ? "New private tab" : "New tab", size: 48, iconSize: 19,
                             weight: .bold) { newTab(shown) }
                .contextMenu { recentlyClosedMenu }
                .place(CGRect(x: 16, y: rowY, width: 48, height: 48))
            groupPicker
                .frame(width: W, height: 48)
                .position(x: W / 2 - 27, y: rowY + 24)
            SpotCircleButton(symbol: groupsMenu ? "xmark" : "ellipsis", label: "More", size: 48, iconSize: 19,
                             weight: .heavy) {
                withAnimation(Spot.motion) { groupsMenu.toggle() }
            }
            .place(CGRect(x: W - 118, y: rowY, width: 48, height: 48))
            SpotCircleButton(symbol: "checkmark", label: "Go to Start Page", size: 48, iconSize: 19, weight: .bold) {
                groupsMenu = false
                startPage(shown)
            }
            .place(CGRect(x: W - 64, y: rowY, width: 48, height: 48))
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }

    /// Safari's tab-group switch: a glass pill as wide as its labels, the
    /// chosen one lit by a glass highlight that slides between them.
    /// Private is an incognito mark.
    private var groupPicker: some View {
        let segments = HStack(spacing: 2) {
            segment(.privateTabs) {
                IncognitoIcon()
                    .frame(width: 24, height: 24)
                    .padding(.horizontal, 6)
                    .accessibilityLabel("Private")
            }
            ForEach(model.spaces.spaces) { space in
                segment(.space(space.id)) {
                    Text(groupName(space)).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.4, maximumDistance: 9).onEnded { _ in
                    guard cardLift == nil, pillOffset == 0 else { return }
                    withAnimation(simpleMotion ? PoyoluMotion.fade : PoyoluMotion.present) {
                        groupsMenu = false
                        spaceMenu = space.id
                    }
                })
                .accessibilityAction(named: "Manage Space") { spaceMenu = space.id }
            }
            // A new, empty tab group, at the end of the groups.
            Button(action: addGroup) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.55))
                        .frame(width: 44, height: 44)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New Tab Group")
        }
        .padding(4)
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if abs(width - segmentsWidth) > 0.5 { segmentsWidth = width }
        }
        // One copy of the groups, in a scroll view that only scrolls when
        // they don't fit. (Two copies, measured against each other, could
        // keep re-measuring each other and freeze the grid.)
        return ScrollView(.horizontal) {
            segments
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(width: max(1, min(segmentsWidth, W - 198)), height: 48)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("spot")) } action: { groupPickerFrame = $0 }
        .spotGlass(Capsule())
        .clipShape(Capsule())
    }

    private func addGroup() {
        withAnimation(simpleMotion ? nil : PoyoluMotion.resize) {
            let space = model.spaces.addSpace(named: "Group \(model.spaces.spaces.count)")
            shown = .space(space.id)
            groupsMenu = false
            // A real Space at once: current, with its own start page.
            model.enterSpace(space.id)
            // As in Safari, name it straight away (or keep the default).
            startRenaming(spaceID: space.id, new: true)
        }
    }

    private func spaceActions(_ space: SpaceStore.Space) -> some View {
        let frame = segmentFrames[.space(space.id)] ?? groupPickerFrame
        let width = min(264, W - 32)
        let x = max(width / 2 + 16, min(W - width / 2 - 16, frame.midX))
        let anchor = UnitPoint(x: max(0, min(1, (frame.midX - x) / width + 0.5)), y: 1)
        let peers = model.spaces.spaces
        return ZStack(alignment: .topLeading) {
            Color.black.opacity(0.15).onTapGesture { spaceMenu = nil }
            ScrollView {
                VStack(spacing: 0) {
                    Text(groupName(space)).font(.headline).padding(.top, 12)
                    groupColors(space)
                    groupRow("Rename", symbol: "pencil") { spaceMenu = nil; startRenaming(spaceID: space.id) }
                    Menu {
                        Button("Move Left") { model.spaces.shift(space.id, by: -1); spaceMenu = nil }
                            .disabled(peers.first?.id == space.id)
                        Button("Move Right") { model.spaces.shift(space.id, by: 1); spaceMenu = nil }
                            .disabled(peers.last?.id == space.id)
                    } label: {
                        Label("Reorder", systemImage: "arrow.left.arrow.right")
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal)
                    }.disabled(peers.count < 2)
                    groupRow("Move Tabs", symbol: "rectangle.stack") {
                        spaceMenu = nil
                        selectGroup(.space(space.id))
                        beginSelection()
                    }
                    if peers.count > 1 {
                        groupRow("Delete Space…", symbol: "trash", destructive: true) {
                            spaceMenu = nil; deleting = space.id
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: width, height: max(1, min(308, frame.minY - insets.top - 20)))
            .spotDarkGlass(RoundedRectangle(cornerRadius: 24))
            .position(x: x, y: frame.minY - 10 - max(1, min(308, frame.minY - insets.top - 20)) / 2)
            .transition(simpleMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9, anchor: anchor)))
        }
        .frame(width: W, height: H)
    }

    /// Asks for a new name for one group, found by its id at that moment.
    private func startRenaming(spaceID: UUID, new: Bool = false) {
        guard let space = model.spaces.space(spaceID) else { return }
        renamingNew = new
        newName = space.name
        renaming = spaceID
    }

    private func selectGroup(_ section: TabSection) {
        withAnimation(simpleMotion ? nil : PoyoluMotion.resize) {
            pillOffset = 0
            shown = section
            groupsMenu = false
        }
        // Use the same path for a tap and a drop, including the existing
        // Private grid and its lock. Only a normal group changes the Space.
        if case .space(let id) = section { model.enterSpace(id) }
    }

    private func dragGroupPill(_ section: TabSection, by distance: CGFloat) {
        guard shown == section, let frame = segmentFrames[section], !groupPickerFrame.isEmpty else { return }
        let left = min(0, groupPickerFrame.minX + 4 - frame.minX)
        let right = max(0, groupPickerFrame.maxX - 4 - frame.maxX)
        pillOffset = min(max(distance, left), right)
    }

    private func dropGroupPill(_ section: TabSection, at point: CGPoint?) {
        if let point, shown == section, groupPickerFrame.contains(point),
           let target = segmentFrames.exactSection(containing: point),
           target != section,
           model.spaces.spaces.contains(where: { target == .space($0.id) }) || target == .privateTabs {
            selectGroup(target)
        } else {
            withAnimation(simpleMotion ? nil : PoyoluMotion.resize) { pillOffset = 0 }
        }
    }

    private func segment<Label: View>(_ section: TabSection, @ViewBuilder label: () -> Label) -> some View {
        let on = highlightedSection == section
        let button = Button { if spaceMenu == nil { selectGroup(section) } } label: {
            label()
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.55))
                .padding(.horizontal, 14)
                .frame(minWidth: 52)
                .frame(height: PoyoluSpacing.touch)
                .background {
                    if on {
                        Capsule()
                            .fill(Color.white.opacity(0.2))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6))
                            .matchedGeometryEffect(id: "groupHighlight", in: groupSpace)
                            .offset(x: pillOffset)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        return Group {
            if on {
                button.gesture(SpacePillDrag(
                    changed: { dragGroupPill(section, by: $0) },
                    finished: { dropGroupPill(section, at: $0) }
                ))
            } else {
                button
            }
        }
        .scaleEffect(!simpleMotion && dragHover == section ? 1.08 : 1)
        .animation(simpleMotion ? nil : PoyoluMotion.resize, value: dragHover == section)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("spot")) } action: { segmentFrames[section] = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// The ··· menu, rising from its button above the bar.
    private var groupsPanel: some View {
        ViewThatFits(in: .vertical) {
            groupActions.fixedSize(horizontal: false, vertical: true)
            ScrollView { groupActions }
        }
        .padding(.vertical, 6)
        .frame(width: 260)
        .spotDarkGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .frame(width: W - 32, height: max(0, rowY - 12 - insets.top), alignment: .bottomTrailing)
        .position(x: W / 2, y: (rowY - 12 + insets.top) / 2)
        .transition(simpleMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.91, anchor: .bottomTrailing)))
    }

    private var groupActions: some View {
        let ids = availableIDs
        return VStack(spacing: 0) {
            if case .space(let id) = shown, let space = model.spaces.space(id) {
                groupColors(space)
                Divider().overlay(Color.white.opacity(0.1))
            }
            groupRow("Done", symbol: "checkmark") { done(shown) }
            if !ids.isEmpty {
                Divider().overlay(Color.white.opacity(0.1))
                groupRow("Select Tabs", symbol: "checkmark.circle") { beginSelection() }
            }
            if !isPrivate && !ids.isEmpty {
                groupRow("Review Tabs", symbol: "square.stack") { reviewing = true }
            }
            if !isPrivate && model.moveCount > 0 {
                groupRow("Undo Move", symbol: "arrow.uturn.backward") {
                    movingUndo = false
                    if let source = model.undoMove() { shown = .space(source) }
                }
            }
            if undoCount > 0 {
                Divider().overlay(Color.white.opacity(0.1))
                groupRow(model.canUndoArchive ? "Undo Archive" : "Undo Close", symbol: "arrow.uturn.backward") {
                    movingUndo = false; undoTabs()
                }
            }
            if case .space(let id) = shown, let space = model.spaces.space(id) {
                Divider().overlay(Color.white.opacity(0.1))
                groupRow("Rename Group", symbol: "pencil") { startRenaming(spaceID: space.id) }
                if model.spaces.spaces.count > 1 {
                    Divider().overlay(Color.white.opacity(0.1))
                    groupRow("Delete Space…", symbol: "trash", destructive: true) { deleting = space.id }
                }
            }
            if !ids.isEmpty {
                Divider().overlay(Color.white.opacity(0.1))
                groupRow(isPrivate ? "Close All Private Tabs" : "Close \(ids.count) Unpinned " + (ids.count == 1 ? "Tab" : "Tabs"),
                         symbol: "xmark", destructive: true) {
                    if isPrivate { closeAllPrivate() } else { pendingClose = ids }
                }
            }
            Divider().overlay(Color.white.opacity(0.1))
            groupRow("Settings", symbol: "gearshape") { model.isShowingSettings = true }
        }
    }

    /// The group's colour, which the Haze background takes on: none, or
    /// one of six hues.
    private func groupColors(_ space: SpaceStore.Space) -> some View {
        let hues: [Double] = [12, 40, 100, 168, 212, 280]
        return HStack(spacing: 10) {
            colorDot(nil, on: space.tinted != true, space: space)
            ForEach(hues, id: \.self) { hue in
                colorDot(hue, on: space.tinted == true && space.hue == hue, space: space)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    private func colorDot(_ hue: Double?, on: Bool, space: SpaceStore.Space) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.6)) { model.spaces.setHue(space.id, hue) }
        } label: {
            Circle()
                .fill(hue.map { Color(hue: $0 / 360, saturation: 0.62, brightness: 0.72) } ?? Color.white.opacity(0.12))
                .overlay {
                    if hue == nil {
                        Image(systemName: "circle.slash").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                .overlay(TabFocusRing(visible: on, radius: 16).padding(-3))
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hue == nil ? "No group colour" : "Group colour")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Hold + for the tabs closed lately, as in Safari.
    @ViewBuilder private var recentlyClosedMenu: some View {
        if model.recentlyClosed.isEmpty {
            Text("No Recently Closed Tabs")
        } else {
            Section("Recently Closed Tabs") {
                ForEach(model.recentlyClosed.prefix(12)) { closed in
                    Button {
                        model.reopen(closed)
                        withAnimation(Spot.motion) { model.isShowingTabSwitcher = false }
                    } label: {
                        Label(closed.title.isEmpty ? (closed.url.host() ?? closed.url.absoluteString) : closed.title,
                              systemImage: "arrow.uturn.backward")
                    }
                }
            }
        }
    }

    // MARK: Pinned and search

    /// Pinned tabs: small tiles above the grid, in every tab group.
    private var pinnedRow: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(model.pinnedTabs, id: \.id) { tab in
                pinnedTile(tab)
                    .transition(cardTransition(tab.id))
            }
        }
        .padding(.bottom, 18)
        .animation(simpleMotion ? nil : PoyoluMotion.resize, value: model.pinnedTabIDs)
    }

    private func pinnedTile(_ tab: TabRecord) -> some View {
        let selected = tab.id == model.tabs.selectedID
        let profile = profileLabel(tab)
        return GeometryReader { proxy in
            VStack(spacing: 4) {
                SiteIcon(url: tab.url, size: 34)
                Text(tab.displayTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 6)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .spotGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .opacity(hiddenCard == tab.id ? 0 : 1)
            .overlay { TabFocusRing(visible: selected && hiddenCard != tab.id, radius: 18) }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture { open(tab.id, proxy.frame(in: .named("spot"))) }
            .onAppear { record(proxy.frame(in: .named("spot")), for: tab.id) }
            .onChange(of: proxy.frame(in: .named("spot"))) { _, frame in record(frame, for: tab.id) }
        }
        .frame(height: 74)
        .contextMenu {
                Menu("Move to Space") {
                    ForEach(model.spaces.spaces.filter { $0.id != model.spaces.spaceID(for: tab.id) }) { target in
                        Button(groupName(target)) { transfer(tab.id, to: target.id) }
                    }
                }
            Button { withAnimation(Spot.motion) { model.togglePinned(tab.id) } } label: {
                Label("Unpin Tab", systemImage: "pin.slash")
            }
            Button(role: .destructive) { closeTab(tab.id) } label: { Label("Close Tab", systemImage: "xmark") }
        }
        .accessibilityLabel("Pinned: \(tab.displayTitle)" + (profile.map { ", \($0) profile" } ?? ""))
    }

    /// The search field that a pull at the top of the grid brings down.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            TextField("", text: $query, prompt: Text(isPrivate ? "Search Private Tabs" : "Search Tabs")
                .foregroundStyle(.white.opacity(0.55)))
                .focused($searching)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .font(.system(size: 17))
                .foregroundStyle(.white)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .frame(width: W - 96, height: 44)
        .spotGlass(Capsule())
        .place(CGRect(x: 16, y: insets.top + 7, width: W - 96, height: 44))
        .opacity(searchShown ? 1 : 0)
        .offset(y: searchShown ? 0 : -70)
        .allowsHitTesting(searchShown)
        .accessibilityHidden(!searchShown)
        .animation(simpleMotion ? nil : PoyoluMotion.resize, value: searchShown)
    }

    // MARK: Swipe to close

    /// Swipe a card left or right to close its tab, as in Safari: past
    /// about half a card, or flicked, it flies off and the others close up;
    /// otherwise it springs back.
    private func swipeGesture(_ tab: TabRecord, width: CGFloat) -> CardSwipeGesture {
        CardSwipeGesture { dx in
            guard dragID == nil, menuTab == nil, hiddenCard != tab.id else { return }
            swipes.drag(tab.id, by: dx)
        } ended: { dx, velocity in
            guard swipes.active == tab.id else { return }
            let flick = dx + velocity * 0.2
            if abs(dx) > width * 0.45 || (abs(flick) > width * 1.2 && abs(velocity) > 500) {
                let direction: CGFloat = (abs(flick) > abs(dx) ? flick : dx) < 0 ? -1 : 1
                let exit = simpleMotion ? swipes.offset(tab.id) : direction * W
                withAnimation(simpleMotion ? PoyoluMotion.fade : .easeOut(duration: 0.2),
                              completionCriteria: .removed) {
                    swipes.end(tab.id, exit: exit)
                } completion: {
                    guard swipes.exiting(tab.id) else { return }
                    closeTab(tab.id)
                    swipes.finishExit(tab.id)
                }
            } else {
                withAnimation(simpleMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) {
                    swipes.end(tab.id)
                }
            }
        }
    }

    // MARK: Lift and reorder

    /// Fixed drag slots are local to the grid containing the lifted card.
    private func dragOrder(for id: UUID) -> [UUID] {
        let islands = visibleIslands
        let all = gridTabs.map(\.id)
        if islands.isEmpty { return all }
        if let island = islands.first(where: { $0.members.contains(id) }) {
            return all.filter { island.members.contains($0) }
        }
        let members = Set(islands.flatMap(\.members))
        return all.filter { !members.contains($0) }
    }

    private func liftGesture(_ tab: TabRecord) -> CardLiftGesture {
        CardLiftGesture { point in
            guard swipes.active == nil, !swipes.exiting(tab.id), cardLift == nil, hiddenCard != tab.id,
                  let frame = cardFrames[tab.id], !frame.isEmpty else { return }
            let order = dragOrder(for: tab.id)
            guard let source = order.firstIndex(of: tab.id) else { return }
            let anchor = layout == .list
                ? CGRect(x: 16, y: frame.midY - overviewSize.listRowHeight / 2,
                         width: tabCardWidth, height: overviewSize.listRowHeight)
                : CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height + 28)
            let slots = TabDragSlots(anchor: anchor, anchorIndex: source, columns: columnCount,
                                     count: order.count, gapX: 14, gapY: 16)
            groupsMenu = false
            menuTab = nil
            searchPull = .idle
            var lift = CardLift(id: tab.id, section: shown, original: order,
                                indices: Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) }),
                                source: source, slots: slots, start: point, anchor: anchor,
                                target: source, pointer: LiftPointer(point))
            if query.isEmpty, availableIDs.contains(tab.id) {
                switch shown {
                case .privateTabs: lift.selection = TabLiftSelection(anchor: tab.id, source: nil)
                case .space(let space): lift.selection = TabLiftSelection(anchor: tab.id, source: space)
                }
            }
            cardLift = lift
        } moved: { point in
            updateLift(tab.id, at: point)
        } ended: { point in
            updateLift(tab.id, at: point)
            if dragID == tab.id { drop() }
        } cancelled: {
            if dragID == tab.id { cancelLift() }
        }
    }

    private func secondaryTap(_ point: CGPoint) {
        guard var lift = cardLift, var selection = lift.selection else { return }
        if !isPrivate, groupPickerFrame.contains(point),
           case .space(let space) = segmentFrames.exactSection(containing: point),
           model.spaces.space(space) != nil {
            selection.tapSpace(space)
        } else if dragViewport.contains(point), previewSpace == nil,
                  let id = hitFrames.cards.first(where: { $0.value.contains(point) })?.key,
                  !swipes.exiting(id), hiddenCard != id {
            selection.tapCard(id, eligible: availableIDs)
        } else {
            cancelLift()
            return
        }
        lift.target = lift.source
        lift.selection = selection
        lift.pickupPoint = lift.pointer.point
        withAnimation(simpleMotion ? nil : PoyoluMotion.lift) { cardLift = lift }
    }

    private struct LiftSlot: ViewModifier {
        let held: Bool
        func body(content: Content) -> some View {
            content.opacity(held ? 0 : 1)
                .animation(nil, value: held)
                .accessibilityHidden(held)
        }
    }

    @ViewBuilder private var liftedCard: some View {
        if let lift = cardLift, let tab = model.tabs.tab(lift.id) {
            cardContent(tab, width: lift.anchor.width, lifted: true)
                .background {
                    if let selection = lift.selection, selection.ids.count > 1 {
                        ForEach(Array(selection.pickups.prefix(2).enumerated()), id: \.element) { index, id in
                            if let page = model.tabs.tab(id) {
                                stackCard(page, lift: lift, index: index)
                            }
                        }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if let selection = lift.selection, selection.usedSecondFinger {
                        Text(selection.ids.count.formatted())
                            .font(.headline.monospacedDigit()).foregroundStyle(.black)
                            .padding(10).background(Color.accentColor, in: Circle())
                    }
                }
                .scaleEffect(simpleMotion ? 1 : 1.035)
                .shadow(color: .black.opacity(simpleMotion ? 0 : 0.32), radius: 12, y: 9)
                .transition(.identity)
                .modifier(FollowLift(pointer: lift.pointer, start: lift.start, anchor: lift.anchor))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(simpleMotion ? nil : PoyoluMotion.lift, value: lift.selection?.ids.count)
        }
    }

    private func stackCard(_ page: TabRecord, lift: CardLift, index: Int) -> some View {
        let depth = CGFloat(index + 1)
        let origin = hitFrames.cards[page.id] ?? lift.anchor
        let pickup = lift.pickupPoint ?? lift.start
        let dx = origin.midX - lift.anchor.midX - (pickup.x - lift.start.x)
        let dy = origin.midY - lift.anchor.midY - (pickup.y - lift.start.y)
        return cardContent(page, width: lift.anchor.width, lifted: true)
            .rotationEffect(.degrees(simpleMotion ? 0 : Double(depth) * 2.5))
            .offset(x: depth * 6, y: -depth * 7)
            .zIndex(-Double(index))
            .transition(simpleMotion ? .identity : .asymmetric(
                insertion: .offset(x: dx - depth * 6, y: dy + depth * 7), removal: .identity))
    }

    private func previewShift(for id: UUID) -> CGSize {
        guard let lift = cardLift, let index = lift.indices[id], index != lift.source else { return .zero }
        let next = TabDragSlots.previewIndex(of: index, lifting: lift.source, targeting: lift.target)
        let original = lift.slots.frame(for: index)
        let proposed = lift.slots.frame(for: next)
        return CGSize(width: proposed.minX - original.minX, height: proposed.minY - original.minY)
    }

    private var dragViewport: CGRect {
        let top = insets.top + (searchShown ? 56 : 0)
        return CGRect(x: 0, y: top, width: W, height: max(0, rowY - top))
    }

    private func updateLift(_ id: UUID, at point: CGPoint) {
        guard var lift = cardLift, lift.id == id else { return }
        lift.pointer.point = point
        let previousHover = lift.hover
        let previouslyMoved = lift.hasMoved
        lift.hasMoved = lift.hasMoved || hypot(point.x - lift.start.x, point.y - lift.start.y) > 10
        let hover: TabSection? = groupPickerFrame.contains(point) && !isPrivate
            ? segmentFrames.exactSection(containing: point) : nil
        if case .space(let spaceID) = hover, hover != shown, model.spaces.space(spaceID) != nil {
            lift.hover = hover
        } else {
            lift.hover = nil
        }
        let previousTarget = lift.target
        if lift.selection?.usedSecondFinger != true, canReorder, lift.hasMoved, lift.hover == nil, dragViewport.contains(point),
           let target = lift.slots.index(at: point) {
            lift.target = target
        }
        if lift.target != previousTarget {
            withAnimation(reorderMotion) { cardLift = lift }
        } else if previousHover != lift.hover || previouslyMoved != lift.hasMoved {
            cardLift = lift
        }
    }

    private func cancelInteractions() {
        cancelLift()
        if let active = swipes.active { swipes.end(active) }
    }

    private func cancelLift() {
        guard cardLift != nil else { return }
        cardLift = nil
    }

    private func transfer(_ id: UUID, to target: UUID) {
        let source = model.spaces.spaceID(for: id)
        guard source != target else { return }
        guard model.moveTabs([id], from: source, to: target, following: id) else { return }
        shown = .space(target)
        moveNotice = UUID()
    }

    private func drop() {
        guard scenePhase == .active, model.isShowingTabSwitcher, let lift = cardLift, lift.section == shown,
              let tab = model.tabs.tab(lift.id), dragOrder(for: lift.id) == lift.original else {
            cancelLift()
            return
        }
        if let selection = lift.selection, selection.usedSecondFinger {
            let hover: UUID?
            if case .space(let id) = lift.hover { hover = id } else { hover = nil }
            let inside = dragViewport.contains(lift.pointer.point)
            let eligible = availableIDs.filter { !swipes.exiting($0) }
            if hover == nil, let ids = selection.localSelection(insideGrid: inside, eligible: eligible) {
                beginSelection(ids)
                return
            }
            guard let source = selection.source, let target = selection.dropTarget(hover: hover, insideGrid: inside,
                                                    spaces: Set(model.spaces.spaces.map(\.id)), eligible: eligible) else {
                cancelLift()
                return
            }
            cardLift = nil
            guard model.moveTabs(selection.ids, from: source, to: target, following: selection.anchor) else { return }
            shown = .space(target)
            moveNotice = UUID()
            return
        }
        withAnimation(reorderMotion) {
            if lift.hasMoved, case .space(let spaceID) = lift.hover, tab.mode == .normal {
                transfer(tab.id, to: spaceID)
            } else if canReorder, lift.hasMoved, lift.target != lift.source, dragViewport.contains(lift.pointer.point) {
                let index = TabDragSlots.insertionAnchor(lifting: lift.source, targeting: lift.target,
                                                        count: lift.original.count)
                model.moveTab(tab.id, before: index.map { lift.original[$0] })
            } else if !lift.hasMoved {
                menuTab = tab.id
            }
            cardLift = nil
        }
    }

    /// The held card's menu, in the same glass as every Poyolu menu, just
    /// under (or over) the card.
    private func cardMenuPanel(_ tab: TabRecord, card: CGRect) -> some View {
        let below = card.midY < H * 0.5
        let top = below ? card.maxY + 12 : insets.top + 8
        let bottom = below ? rowY - 12 : card.minY - 12
        let leading = card.midX < W / 2
        return VStack(spacing: 0) {
            if tab.mode == .normal {
                let pinned = model.pinnedTabIDs.contains(tab.id)
                menuRow(pinned ? "Unpin Tab" : "Pin Tab", symbol: pinned ? "pin.slash" : "pin") {
                    model.togglePinned(tab.id)
                }
                ForEach(model.spaces.spaces) { space in
                    if space.id != model.spaces.spaceID(for: tab.id) {
                        Divider().overlay(Color.white.opacity(0.1))
                        menuRow("Move to \(groupName(space))", symbol: "rectangle.stack") {
                            transfer(tab.id, to: space.id)
                        }
                    }
                }
            }
            if let url = tab.url {
                Divider().overlay(Color.white.opacity(0.1))
                menuRow("Copy Link", symbol: "link") { UIPasteboard.general.url = url }
            }
            Divider().overlay(Color.white.opacity(0.1))
            menuRow("Close Tab", symbol: "xmark", destructive: true) { closeTab(tab.id) }
        }
        .padding(.vertical, 6)
        .frame(width: 250)
        .spotDarkGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .frame(width: W - 32, height: max(0, bottom - top), alignment: below
               ? (leading ? .topLeading : .topTrailing) : (leading ? .bottomLeading : .bottomTrailing))
        .position(x: W / 2, y: (top + bottom) / 2)
        .transition(.opacity.combined(with: .scale(scale: 0.7, anchor: below ? .top : .bottom)))
    }

    private func menuRow(_ title: String, symbol: String, destructive: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) {
                menuTab = nil
                action()
            }
        } label: {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 16)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 22)
            }
            .foregroundStyle(destructive ? Color(red: 1, green: 0.42, blue: 0.38) : .white)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func closeAllPrivate() {
        guard isPrivate, !model.isPrivateLocked else { return }
        withAnimation(reduceMotion ? nil : Spot.motion) {
            model.closeAllPrivateTabs()
            model.showPrivateStartPage()
        }
    }

    private func groupRow(_ title: String, symbol: String, destructive: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) {
                groupsMenu = false
                action()
            }
        } label: {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 16)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 22)
            }
            .foregroundStyle(destructive ? Color(red: 1, green: 0.42, blue: 0.38) : .white)
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// An incognito mark: a hat over a pair of glasses.
struct IncognitoIcon: View {
    var body: some View {
        Canvas { context, size in
            let k = min(size.width, size.height) / 24
            var hat = Path()
            hat.move(to: CGPoint(x: 5.2 * k, y: 10 * k))
            hat.addLine(to: CGPoint(x: 7 * k, y: 3.6 * k))
            hat.addQuadCurve(to: CGPoint(x: 9.6 * k, y: 3 * k), control: CGPoint(x: 7.6 * k, y: 2.4 * k))
            hat.addQuadCurve(to: CGPoint(x: 14.4 * k, y: 3 * k), control: CGPoint(x: 12 * k, y: 4.2 * k))
            hat.addQuadCurve(to: CGPoint(x: 17 * k, y: 3.6 * k), control: CGPoint(x: 16.4 * k, y: 2.4 * k))
            hat.addLine(to: CGPoint(x: 18.8 * k, y: 10 * k))
            hat.closeSubpath()
            context.fill(hat, with: .foreground)
            context.fill(Path(roundedRect: CGRect(x: 1.5 * k, y: 10.4 * k, width: 21 * k, height: 2.4 * k),
                              cornerRadius: 1.2 * k), with: .foreground)
            var glasses = Path()
            glasses.addEllipse(in: CGRect(x: 3.4 * k, y: 14.2 * k, width: 6.6 * k, height: 6.6 * k))
            glasses.addEllipse(in: CGRect(x: 14 * k, y: 14.2 * k, width: 6.6 * k, height: 6.6 * k))
            glasses.move(to: CGPoint(x: 10 * k, y: 17 * k))
            glasses.addQuadCurve(to: CGPoint(x: 14 * k, y: 17 * k), control: CGPoint(x: 12 * k, y: 15.6 * k))
            context.stroke(glasses, with: .foreground, lineWidth: 1.9 * k)
        }
        .accessibilityHidden(true)
    }
}

/// Where each group sits in the switcher (see SpotOverview.segmentFrames).
@MainActor
final class SegmentFrames {
    private var frames: [TabSection: CGRect] = [:]

    subscript(section: TabSection) -> CGRect? {
        get { frames[section] }
        set { frames[section] = newValue }
    }

    func exactSection(containing point: CGPoint) -> TabSection? {
        frames.first { $0.value.contains(point) }?.key
    }
}

private struct TabReviewSheet: View {
    @Environment(BrowserModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let space: UUID
    let apply: (Set<UUID>, Int, Bool) -> Void
    @State private var days = 30
    @State private var selection = Set<UUID>()
    @State private var confirm = false

    var body: some View {
        let reasons = model.review(in: space, days: days)
        let candidates = model.tabsInSpace(space).filter { reasons[$0.id] != nil }
        let selected = selection.intersection(reasons.keys)
        NavigationStack {
            List {
                Picker("Inactive for", selection: $days) {
                    ForEach([1, 7, 14, 30, 90], id: \.self) { Text("\($0) days").tag($0) }
                }
                Section("This Space · \(selected.count) selected") {
                    if candidates.isEmpty { Text("No duplicate or inactive tabs.") }
                    ForEach(candidates) { page in
                        Button {
                            if !selection.insert(page.id).inserted { selection.remove(page.id) }
                        } label: {
                            HStack {
                                Image(systemName: selection.contains(page.id) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading) {
                                    Text(page.displayTitle).lineLimit(1)
                                    Text((reasons[page.id] ?? "") + " · " + AddressResolver.displayHost(for: page.url))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(minHeight: 44)
                        }
                    }
                }
                Section {
                    Button("Review \(selected.count) selected tabs…") { confirm = true }.disabled(selected.isEmpty)
                } footer: { Text("Current and pinned tabs are protected. Undo restores pages and order. Unsaved edits may be lost.") }
            }
            .navigationTitle("Review Tabs")
            .toolbar { Button("Done") { dismiss() } }
            .onChange(of: days) { _, _ in selection.removeAll() }
            .confirmationDialog("Apply to \(selected.count) tabs?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Archive") { apply(selected, days, true); dismiss() }
                Button("Close", role: .destructive) { apply(selected, days, false); dismiss() }
            }
        }
    }
}

@Observable
private final class LiftPointer {
    var point: CGPoint
    init(_ point: CGPoint) { self.point = point }
}

/// A pointer sample invalidates only the lifted overlay. The source grid
/// changes when the slot, hover target or selection changes.
private struct FollowLift: ViewModifier {
    let pointer: LiftPointer
    let start: CGPoint
    let anchor: CGRect
    func body(content: Content) -> some View {
        content.position(x: anchor.midX + pointer.point.x - start.x,
                         y: anchor.midY + pointer.point.y - start.y)
            .animation(nil, value: pointer.point)
    }
}
