import Foundation

/// A control that can sit on the floating island, in the page menu, or
/// nowhere. The address pill and the menu button always stay on the island.
enum ToolbarItemKind: String, Codable, CaseIterable, Identifiable {
    case pill
    case back
    case forward
    case share
    case menu
    case tabs
    case reader
    case bookmark
    case newTab
    case desktop
    case find

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pill: "Address"
        case .back: "Back"
        case .forward: "Forward"
        case .share: "Share"
        case .menu: "Menu"
        case .tabs: "Tabs"
        case .reader: "Reader"
        case .bookmark: "Pin to Essentials"
        case .newTab: "New Tab"
        case .desktop: "Desktop Site"
        case .find: "Find in Page"
        }
    }

    var symbol: String {
        switch self {
        case .pill: "magnifyingglass"
        case .back: "chevron.backward"
        case .forward: "chevron.forward"
        case .share: "square.and.arrow.up"
        case .menu: "ellipsis"
        case .tabs: "square.on.square"
        case .reader: "textformat.size"
        case .bookmark: "pin"
        case .newTab: "plus"
        case .desktop: "desktopcomputer"
        case .find: "doc.text.magnifyingglass"
        }
    }

    /// The pill and the menu can't leave the island: without them there'd be
    /// no way to type an address or reach the rest of the controls.
    var isLocked: Bool { self == .pill || self == .menu }
}

enum ToolbarPlacement: String, Codable, CaseIterable, Identifiable {
    case island
    case menu
    case off

    var id: String { rawValue }
    var title: String {
        switch self {
        case .island: "Bar"
        case .menu: "Menu"
        case .off: "Off"
        }
    }
}

enum IslandLayout: String, Codable, CaseIterable, Identifiable {
    /// Each control is its own piece of Liquid Glass, floating over the page.
    case floating
    case twoRow
    case oneRow

    var id: String { rawValue }
    var title: String {
        switch self {
        case .floating: "Floating"
        case .twoRow: "Two rows"
        case .oneRow: "One row"
        }
    }
}

enum IslandGlass: String, Codable, CaseIterable, Identifiable {
    case tinted
    case clear
    case smoke

    var id: String { rawValue }
    var title: String {
        switch self {
        case .tinted: "Tinted by site"
        case .clear: "Clear"
        case .smoke: "Smoke"
        }
    }
}

enum AddressDisplay: String, Codable, CaseIterable, Identifiable {
    case domain
    case title

    var id: String { rawValue }
    var title: String { self == .domain ? "Domain" : "Page title" }
}

/// Where the bar sits on a phone. (On iPad it's always at the top.)
enum BarPosition: String, Codable, CaseIterable, Identifiable {
    case bottom, top
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// What swiping the bar sideways does.
enum SideSwipeAction: String, Codable, CaseIterable, Identifiable {
    case switchTabs, backForward, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .switchTabs: "Switch tabs"
        case .backForward: "Back and forward"
        case .off: "Nothing"
        }
    }
}

/// What swiping the bar up does.
enum UpSwipeAction: String, Codable, CaseIterable, Identifiable {
    case tabOverview, pageMenu, newTab, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tabOverview: "Show all tabs"
        case .pageMenu: "Open page menu"
        case .newTab: "New tab"
        case .off: "Nothing"
        }
    }
}

/// What pressing and holding the address does.
enum HoldAction: String, Codable, CaseIterable, Identifiable {
    case menu, copyLink, reload, newTab
    var id: String { rawValue }
    var title: String {
        switch self {
        case .menu: "Show menu"
        case .copyLink: "Copy link"
        case .reload: "Reload"
        case .newTab: "New tab"
        }
    }
}

/// How the floating island is laid out, like Quiche's customisable toolbar.
/// Saved as JSON in user defaults.
struct ToolbarConfig: Codable, Equatable {
    struct Entry: Codable, Equatable, Identifiable {
        var kind: ToolbarItemKind
        var placement: ToolbarPlacement
        var id: ToolbarItemKind { kind }
    }

    var layout: IslandLayout
    var glass: IslandGlass
    var address: AddressDisplay
    /// Every kind, once, in island order.
    var entries: [Entry]
    // Added later, so optional: older saves still decode.
    var position: BarPosition?
    var sideSwipe: SideSwipeAction?
    var upSwipe: UpSwipeAction?
    var hold: HoldAction?

    var barPosition: BarPosition {
        get { position ?? .bottom }
        set { position = newValue }
    }
    var sideSwipeAction: SideSwipeAction {
        get { sideSwipe ?? .switchTabs }
        set { sideSwipe = newValue }
    }
    var upSwipeAction: UpSwipeAction {
        get { upSwipe ?? .tabOverview }
        set { upSwipe = newValue }
    }
    var holdAction: HoldAction {
        get { hold ?? .menu }
        set { hold = newValue }
    }

    /// Applies a preset's layout and buttons, keeping position and gestures.
    mutating func apply(_ preset: Preset) {
        let chosen = ToolbarConfig.preset(preset)
        layout = chosen.layout
        glass = chosen.glass
        address = chosen.address
        entries = chosen.entries
    }

    enum Preset: String, CaseIterable, Identifiable {
        case floating, full, compact, minimal
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    static func preset(_ preset: Preset) -> ToolbarConfig {
        func entries(_ island: [ToolbarItemKind], menu: [ToolbarItemKind]) -> [Entry] {
            var list = island.map { Entry(kind: $0, placement: .island) }
            list += menu.map { Entry(kind: $0, placement: .menu) }
            let used = Set(island + menu)
            list += ToolbarItemKind.allCases.filter { !used.contains($0) }.map { Entry(kind: $0, placement: .off) }
            return list
        }
        switch preset {
        case .floating:
            return ToolbarConfig(layout: .floating, glass: .smoke, address: .domain,
                                 entries: entries([.back, .pill, .tabs, .menu],
                                                  menu: [.share, .bookmark, .reader, .find, .forward, .newTab, .desktop]))
        case .full:
            return ToolbarConfig(layout: .twoRow, glass: .tinted, address: .domain,
                                 entries: entries([.pill, .back, .forward, .share, .bookmark, .tabs, .menu],
                                                  menu: [.reader, .newTab, .desktop, .find]))
        case .compact:
            return ToolbarConfig(layout: .oneRow, glass: .tinted, address: .domain,
                                 entries: entries([.back, .pill, .tabs, .menu],
                                                  menu: [.forward, .share, .bookmark, .reader, .newTab, .desktop, .find]))
        case .minimal:
            return ToolbarConfig(layout: .oneRow, glass: .clear, address: .title,
                                 entries: entries([.pill, .menu],
                                                  menu: [.back, .forward, .tabs, .share, .bookmark, .reader, .newTab, .desktop, .find]))
        }
    }

    static let standard = preset(.floating)

    /// The kinds with a placement, in order.
    func kinds(_ placement: ToolbarPlacement) -> [ToolbarItemKind] {
        entries.filter { $0.placement == placement }.map(\.kind)
    }

    func placement(of kind: ToolbarItemKind) -> ToolbarPlacement {
        entries.first { $0.kind == kind }?.placement ?? .off
    }

    mutating func setPlacement(_ placement: ToolbarPlacement, for kind: ToolbarItemKind) {
        guard !kind.isLocked, let index = entries.firstIndex(where: { $0.kind == kind }) else { return }
        entries[index].placement = placement
    }

    mutating func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        entries.move(fromOffsets: offsets, toOffset: destination)
    }

    /// The preset this matches, if any.
    var matchingPreset: Preset? {
        Preset.allCases.first {
            let preset = ToolbarConfig.preset($0)
            return preset.layout == layout && preset.glass == glass && preset.address == address
                && preset.entries == entries
        }
    }

    /// Repairs a saved config from an older build: every kind exactly once,
    /// the locked ones on the island.
    private mutating func normalize() {
        var seen = Set<ToolbarItemKind>()
        entries = entries.filter { seen.insert($0.kind).inserted }
        for kind in ToolbarItemKind.allCases where !seen.contains(kind) {
            entries.append(Entry(kind: kind, placement: kind.isLocked ? .island : .off))
        }
        for index in entries.indices where entries[index].kind.isLocked {
            entries[index].placement = .island
        }
    }

    private static let key = "poyolu.toolbar.v1"
    /// Set once the floating Liquid Glass redesign has been adopted.
    private static let floatingAdoptedKey = "poyolu.toolbar.floatingAdopted"

    static func load(from defaults: UserDefaults = .standard) -> ToolbarConfig {
        // The redesign moves everyone to the floating toolbar once, keeping
        // what their address shows. After that, their choices stand.
        if !defaults.bool(forKey: floatingAdoptedKey) {
            defaults.set(true, forKey: floatingAdoptedKey)
            var adopted = ToolbarConfig.standard
            if let data = defaults.data(forKey: key),
               let old = try? JSONDecoder().decode(ToolbarConfig.self, from: data) {
                adopted.address = old.address
            }
            adopted.save(to: defaults)
            return adopted
        }
        guard let data = defaults.data(forKey: key),
              var config = try? JSONDecoder().decode(ToolbarConfig.self, from: data) else { return .standard }
        config.normalize()
        return config
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }
}

/// Bar settings for one site, set from its page menu.
struct SiteBar: Codable, Equatable {
    /// Take on the site's colour (when the bar is tinted by site).
    var tint: Bool?
    /// Shrink while scrolling down.
    var shrink: Bool?

    var isEmpty: Bool { tint == nil && shrink == nil }

    private static let key = "poyolu.siteBars.v1"

    static func load(from defaults: UserDefaults = .standard) -> [String: SiteBar] {
        guard let data = defaults.data(forKey: key),
              let bars = try? JSONDecoder().decode([String: SiteBar].self, from: data) else { return [:] }
        return bars
    }

    static func save(_ bars: [String: SiteBar], to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(bars) { defaults.set(data, forKey: key) }
    }
}
