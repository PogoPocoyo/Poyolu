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
    case reload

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
        case .reload: "Reload"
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
        case .reload: "arrow.clockwise"
        }
    }

    /// The pill and the menu can't leave the island: without them there'd be
    /// no way to type an address or reach the rest of the controls.
    var isLocked: Bool { self == .pill || self == .menu }

    /// The buttons the navigation bar can hold, in Customize Navigation Bar.
    static let barChoices: [ToolbarItemKind] = [.back, .forward, .pill, .tabs, .menu, .share, .reload]
    var barTitle: String { self == .menu ? "More" : (self == .pill ? "Address" : title) }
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
        case .backForward: "Back / forward"
        case .off: "Off"
        }
    }
}

/// What swiping the bar up does.
enum UpSwipeAction: String, Codable, CaseIterable, Identifiable {
    case tabOverview, pageMenu, newTab, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tabOverview: "Show tabs"
        case .pageMenu: "Open menu"
        case .newTab: "New tab"
        case .off: "Off"
        }
    }
}

/// What pressing and holding the address does.
enum HoldAction: String, Codable, CaseIterable, Identifiable {
    case copyLink, editAddress, reload, off
    var id: String { rawValue }
    var title: String {
        switch self {
        case .copyLink: "Copy link"
        case .editAddress: "Edit address"
        case .reload: "Reload"
        case .off: "Off"
        }
    }
}

/// How the floating island is laid out, like Quiche's customisable toolbar.
enum QuickAction: String, Codable, CaseIterable {
    case disabled = "Off"
    case commands = "Command bar"
    case tabs = "Tab overview"
    case reload = "Reload or stop"
    case copy = "Copy link"
    case paste = "Smart paste"
    case newTab = "New tab"

    // Retired shortcuts become inert without resetting other toolbar choices.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = QuickAction(rawValue: raw) ?? .disabled
    }
}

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
    var doubleTap: QuickAction?
    var swipeDown: QuickAction?
    /// Tint the bar to the page's own colour.
    var siteTint: Bool?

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
        get { hold ?? .copyLink }
        set { hold = newValue }
    }
    var matchesSiteColor: Bool {
        get { siteTint ?? true }
        set { siteTint = newValue }
    }
    var twoRows: Bool {
        get { layout == .twoRow }
        set { layout = newValue ? .twoRow : .floating }
    }
    /// Dark "tinted" glass instead of clear glass.
    var darkGlass: Bool {
        get { glass == .smoke }
        set { glass = newValue ? .smoke : .clear }
    }

    /// The bar's buttons, in order (the address included).
    var barKinds: [ToolbarItemKind] { kinds(.island).filter { ToolbarItemKind.barChoices.contains($0) } }

    /// Include hidden choices so customization and reordering use the same sequence.
    var orderedBarChoices: [ToolbarItemKind] {
        entries.compactMap { ToolbarItemKind.barChoices.contains($0.kind) ? $0.kind : nil }
    }

    /// Moves a bar choice up one place among the bar choices.
    mutating func moveUp(_ kind: ToolbarItemKind) {
        let order = orderedBarChoices
        guard let i = order.firstIndex(of: kind), i > 0,
              let a = entries.firstIndex(where: { $0.kind == kind }),
              let b = entries.firstIndex(where: { $0.kind == order[i - 1] }) else { return }
        entries.swapAt(a, b)
    }

    /// Applies a preset's layout and buttons, keeping position and gestures.
    mutating func apply(_ preset: Preset) {
        entries = ToolbarConfig.preset(preset).entries
    }

    enum Preset: String, CaseIterable, Identifiable {
        case full, compact, minimal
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
        // The rest (reader, find, pin, new tab, desktop) live in the page menu.
        let rest: [ToolbarItemKind] = [.reader, .bookmark, .newTab, .desktop, .find]
        func config(_ bar: [ToolbarItemKind], _ menu: [ToolbarItemKind]) -> ToolbarConfig {
            var list = bar.map { Entry(kind: $0, placement: .island) }
            list += menu.map { Entry(kind: $0, placement: .menu) }
            list += rest.map { Entry(kind: $0, placement: .off) }
            return ToolbarConfig(layout: .floating, glass: .clear, address: .domain, entries: list)
        }
        switch preset {
        case .full:
            return config([.back, .forward, .pill, .tabs, .menu], [.share, .reload])
        case .compact:
            return config([.back, .pill, .tabs, .menu], [.forward, .share, .reload])
        case .minimal:
            return config([.pill, .menu], [.back, .tabs, .forward, .share, .reload])
        }
    }

    static let standard = preset(.compact)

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

    /// The preset this matches, if any.
    var matchingPreset: Preset? {
        Preset.allCases.first { ToolbarConfig.preset($0).barKinds == barKinds }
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
    private static let floatingAdoptedKey = "poyolu.toolbar.spotlightAdopted"

    static func load(from defaults: UserDefaults = .standard) -> ToolbarConfig {
        // The Spotlight redesign moves everyone to its compact bar once,
        // keeping what their address shows. After that, their choices stand.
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
