import PoyoluCore
import SwiftUI
import UIKit

/// The screens inside Settings.
enum SettingsPane: Hashable {
    case root, custom, toolbar, engine, privacy, passwords, advanced, tabs, websites
    case privacyReport, secureDNS, profiles, about, appearance, filters, privateSignIns, downloads, performance
}

enum SettingsAppearance {
    static let motionKey = "settings.cascadingMotion"
    static let flatKey = "settings.flatGray"
}

/// Full-screen Settings layered over the live browser, with no separate navigation bar.
struct SettingsView: View {
    @Environment(BrowserModel.self) private var model
    @State private var path: [SettingsPane] = []
    @Environment(\.settingsRisen) private var risen
    @AppStorage(SettingsAppearance.motionKey) private var animations = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage(SettingsAppearance.flatKey) private var flat = false
    private var motion: Animation? { animations && !reduceMotion ? Spot.motion : nil }

    var body: some View {
        NavigationStack(path: $path) {
            SettingsRootPane(open: open, close: close)
                .navigationDestination(for: SettingsPane.self) { pane in
                    destination(pane)
                }
        }
        // Opened straight on an inner pane: that pane fades in while
        // the root uses its entrance cascade. The browser owns dismissal.
        .opacity(risen || path.isEmpty ? 1 : 0)
        .animation(motion, value: risen)
        .environment(\.colorScheme, .dark)
        .environment(\.settingsDone, close)
        .environment(\.spotGroupGlass, !flat && !reduceTransparency)
        .environment(\.settingsMotionEnabled, motion != nil)
        .containerBackground(Color.clear, for: .navigation)
        .tint(.white)
        .onAppear {
            switch model.settingsStart {
            case .root: path = []
            case .toolbar: path = [.custom, .toolbar]
            case let pane: path = [pane]
            }
            model.settingsStart = .root
        }
    }

    @ViewBuilder private func destination(_ pane: SettingsPane) -> some View {
        switch pane {
        case .root:
            SettingsRootPane(open: open, close: close)
        case .appearance:
            SettingsAppearancePane(back: back)
        case .custom:
            CustomizePane(open: open, back: back)
        case .toolbar:
            NavigationBarPane(back: back)
        case .engine:
            EnginePane(back: back)
        case .privacy:
            PrivacyPane(open: open, back: back)
        case .profiles:
            SpotPane(title: "Sign-in profiles", back: back) { SpotProfilesSettings() }
        case .privacyReport:
            PrivacyReportPane(back: back)
        case .secureDNS:
            SecureDNSPane(back: back)
        case .tabs:
            TabsPane(back: back)
        case .websites:
            WebsitesPane(open: open, back: back)
        case .passwords:
            SettingsFormPane(title: "Passwords", back: back) {
                PasswordsSettingsView()
            }
        case .about:
            SettingsFormPane(title: "About", back: back) {
                AboutSettingsView()
            }
        case .advanced:
            SettingsFormPane(title: "Advanced", back: back) {
                AdvancedSettingsView(open: open)
            }
        case .filters:
            SettingsFormPane(title: "Protection", back: back) {
                BlockingSettingsView()
            }
        case .privateSignIns:
            SettingsFormPane(title: "Private sign-ins", back: back) {
                PrivateSignInsView()
            }
        case .performance:
            SettingsFormPane(title: "Performance", back: back) { PerformanceView() }
        case .downloads:
            SettingsFormPane(title: "Downloads", back: back) {
                DownloadSettingsView()
            }
        }
    }

    private var navigationTransaction: Transaction {
        var transaction = Transaction(animation: motion)
        transaction.disablesAnimations = motion == nil
        return transaction
    }

    private func open(_ pane: SettingsPane) {
        withTransaction(navigationTransaction) { path.append(pane) }
    }

    private func back() {
        if path.isEmpty { close() }
        else { withTransaction(navigationTransaction) { path.removeLast() } }
    }

    private func close() {
        model.isShowingSettings = false
    }
}

/// Shared inline title and navigation. No system navigation bar is shown.
private struct SettingsHeading: View {
    let title: String
    var root = false
    let back: () -> Void
    @Environment(\.settingsDone) private var done

    var body: some View {
        HStack(spacing: 10) {
            if !root {
                Button(action: back) {
                    Image(systemName: "chevron.backward")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background { SettingsControlSurface(shape: Circle()) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
            }
            Text(title)
                .font(root ? .largeTitle.bold() : .title2.bold())
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Done", action: root ? back : done)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minWidth: 44, minHeight: 44)
                .background { SettingsControlSurface(shape: Capsule()) }
                .contentShape(Capsule())
                .buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.top, 10)
        .foregroundStyle(.white)
    }
}

private struct SettingsControlSurface<S: Shape>: View {
    @Environment(\.spotGroupGlass) private var glass
    let shape: S

    var body: some View {
        if glass { shape.fill(.thinMaterial) }
        else { shape.fill(Color.white.opacity(0.10)) }
    }
}

private struct SettingsFormPane<Content: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        SettingsPaneLayout(title: title, back: back) {
            content.scrollContentBackground(.hidden)
        }
    }
}

/// Places Form and custom panes in the same navigation and scrolling chrome.
private struct SettingsPaneLayout<Content: View>: View {
    let title: String
    var root = false
    let back: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 8) {
            SettingsHeading(title: title, root: root, back: back)
                .padding(.horizontal, 16)
                .skyRise(-1, enabled: root)
            content
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
        }
        .foregroundStyle(.white)
        .containerBackground(Color.clear, for: .navigation)
        .toolbar(.hidden, for: .navigationBar)
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    guard !root, value.startLocation.x < 28, value.translation.width > 80,
                          abs(value.translation.height) < value.translation.width * 0.6 else { return }
                    back()
                }
        )
    }
}

private struct SpotPane<Content: View>: View {
    let title: String
    var large = false
    let back: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        SettingsPaneLayout(title: title, root: large, back: back) {
            ScrollView {
                VStack(spacing: 0) { content }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 32)
            }
        }
    }
}

/// Matching choice rows for Settings, with an announced selection.
private struct SettingsChoiceRow: View {
    let title: String
    var subtitle: String? = nil
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SpotRow(title: title, subtitle: subtitle) {
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Spot.accent)
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SettingsAppearancePane: View {
    @AppStorage(SettingsAppearance.flatKey) private var flat = false
    @AppStorage(SettingsAppearance.motionKey) private var animations = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let back: () -> Void

    var body: some View {
        SpotPane(title: "Settings appearance", back: back) {
            SpotLabel("Background")
            SpotGroup {
                backgroundOption("Frosted Glass", subtitle: "Blur the browser behind Settings", useFlat: false)
                backgroundOption("Flat Gray", subtitle: "Use a solid gray tint", useFlat: true)
            }
            if reduceTransparency {
                Text("iOS Reduce Transparency uses the solid background while it is on.")
                    .font(.footnote).foregroundStyle(Spot.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 8)
            }

            SpotLabel("Motion")
            SpotGroup {
                SpotToggleRow(title: "Settings animations",
                              subtitle: "Stagger the entrance of sections and search results",
                              isOn: animations) { animations = $0 }
            }
            if reduceMotion {
                Text("iOS Reduce Motion keeps these transitions off while it is on.")
                    .font(.footnote).foregroundStyle(Spot.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.top, 8)
            }
        }
    }

    private func backgroundOption(_ title: String, subtitle: String, useFlat: Bool) -> some View {
        SettingsChoiceRow(title: title, subtitle: subtitle, selected: flat == useFlat) {
            flat = useFlat
        }
    }
}

struct SettingsIndex {
    struct Entry: Identifiable {
        var id: String { title }
        let title: String
        let detail: String
        let keywords: String
        let pane: SettingsPane

        init(_ title: String, _ detail: String, _ keywords: String, _ pane: SettingsPane) {
            self.title = title
            self.detail = detail
            self.keywords = keywords
            self.pane = pane
        }
    }

    static let entries: [Entry] = [
        .init("Settings appearance", "Frosted Glass, Flat Gray and motion", "animation cascade blur reduce motion transparency", .appearance),
        .init("Customize", "Start page and browser toolbar", "wallpaper haze spotlight palette drift grain essentials", .custom),
        .init("Navigation bar", "Choose and reorder toolbar controls", "address menu bottom top customize toolbar gestures double tap swipe hold", .toolbar),
        .init("Search engine", "Default provider and custom search URL", "duckduckgo google query template", .engine),
        .init("Tabs & Spaces", "Grid or list, size, grouping, sorting and archives", "tab organizer layout card pinned group sort archive", .tabs),
        .init("Sign-in profiles", "Separate cookies, logins and Spaces", "profile account tab spaces switch sessions", .profiles),
        .init("Automatically clear site data", "Choose sites under a sign-in profile", "auto clear delete remove cookies storage on close", .profiles),
        .init("Privacy and blocking", "Content blocking, clean links and Private tabs", "presets standard strict custom adblock tracking cookies face id passcode lock private incognito", .privacy),
        .init("Filter lists", "Manage and refresh blocking lists", "easylist tracker adblocking ublock cookie update protection adguard custom subscription", .filters),
        .init("Privacy Report", "Review blocked trackers", "statistics privacy report clear", .privacyReport),
        .init("Secure DNS", "Choose an encrypted DNS provider", "dns cloudflare quad9 network", .secureDNS),
        .init("Private sign-ins", "Manage exceptions for Private browsing", "private sites cookies sign in incognito", .privateSignIns),
        .init("Websites", "Dark pages, HTTPS and Picture in Picture", "pip video dark shade https only", .websites),
        .init("Page tools", "Find Reader, translation, desktop layout and hidden items in the page menu", "translate translating text force desktop hide distracting items restore all", .websites),
        .init("Passwords", "Apple Passwords and AutoFill", "login credential keychain passkeys ios", .passwords),
        .init("Downloads", "Choose where files are saved", "save folder files download", .downloads),
        .init("Advanced", "Launch behavior, backup and performance", "import export restore diagnostic startup history", .advanced),
        .init("Performance", "Launch timings, recent page loads and crash reports", "diagnostics startup crash speed logs", .performance),
        .init("About", "Version, build number and What’s New", "release notes changelog install ipa", .about)
    ]

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    static func matches(_ query: String) -> [Entry] {
        let tokens = normalized(query).split { !$0.isLetter && !$0.isNumber }
        guard !tokens.isEmpty else { return [] }
        return entries.filter { entry in
            let text = normalized([entry.title, entry.detail, entry.keywords].joined(separator: " "))
            return tokens.allSatisfy { text.contains($0) }
        }
    }
}

private struct SettingsSearchResults: View {
    let query: String
    let open: (SettingsPane) -> Void
    @Environment(\.settingsMotionEnabled) private var motion
    @State private var revealedIDs: [String] = []

    var body: some View {
        let results = SettingsIndex.matches(query)
        let ids = results.map(\.id)
        let revealed = !motion || revealedIDs == ids
        SpotLabel(results.isEmpty ? "Search" : "\(results.count) \(results.count == 1 ? "result" : "results")")
        if results.isEmpty {
            ContentUnavailableView.search(text: query)
                .padding(.vertical, 12)
        } else {
            VStack(spacing: 8) {
                ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                    SpotGroup {
                        SpotLinkRow(title: result.title, subtitle: result.detail) { open(result.pane) }
                    }
                    .opacity(revealed ? 1 : 0)
                    .offset(y: revealed ? 0 : 8)
                    .animation(motion && revealed ? .easeOut(duration: 0.23).delay(Double(min(index, 8)) * 0.025) : nil,
                               value: revealed)
                    .allowsHitTesting(revealed)
                    .accessibilityHidden(!revealed)
                }
            }
            .task(id: ids) {
                guard motion else { return }
                // Let new results lay out once, then animate without restarting the keyboard.
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled else { return }
                revealedIDs = ids
            }
        }
    }
}

// MARK: - Root

private struct SettingsRootPane: View {
    @Environment(BrowserModel.self) private var model
    @AppStorage(StartLook.backgroundKey) private var background = StartBackground.haze.rawValue
    @AppStorage(StartLook.followTabKey) private var followTab = true
    let open: (SettingsPane) -> Void
    let close: () -> Void
    @State private var query = ""
    @State private var entranceRevealed = false
    @Environment(\.settingsMotionEnabled) private var motionEnabled
    @FocusState private var searchFocused: Bool

    var body: some View {
        SpotPane(title: "Settings", large: true, back: close) {
            searchField
                .padding(.top, 12)
                .skyRise(0)
            if query.split(whereSeparator: \.isWhitespace).isEmpty {
                categories
            } else {
                SettingsSearchResults(query: query) { result in
                    searchFocused = false
                    open(result)
                }
            }
        }
        // NavigationStack mounts its root asynchronously. Drive the cascade
        // from the mounted pane, not the parent overlay's background timer.
        .environment(\.settingsRisen, entranceRevealed)
        .task(id: motionEnabled) {
            guard motionEnabled else {
                entranceRevealed = true
                return
            }
            guard !entranceRevealed else { return }
            do { try await Task.sleep(for: .milliseconds(64)) }
            catch { return }
            entranceRevealed = true
        }
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("Find a setting", text: $query)
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit {
                    guard let match = SettingsIndex.matches(query).first else { return }
                    searchFocused = false
                    open(match.pane)
                }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear settings search")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 50)
        .background { SettingsControlSurface(shape: RoundedRectangle(cornerRadius: 19)) }
    }

    private var categories: some View {
        VStack(spacing: 0) {
            category("Customize", step: 1) {
                Button { open(.custom) } label: {
                    HStack(spacing: 14) {
                        BackgroundPreview(spotlight: background == StartBackground.spotlight.rawValue, cornerRadius: 14)
                            .frame(width: 56, height: 72)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Customize").font(.system(size: 17, weight: .bold))
                            Text(customSubtitle).font(.system(size: 14)).foregroundStyle(.white.opacity(0.6))
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 96)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                SpotLinkRow(title: "Settings appearance", subtitle: "Frosted Glass, Flat Gray and motion") { open(.appearance) }
            }
            category("Browse & protect", step: 2) {
                SpotLinkRow(title: "Search engine", value: model.settings.searchEngine.displayName) { open(.engine) }
                SpotLinkRow(title: "Privacy and blocking",
                            value: model.settings.contentBlocking ? "On" : "Off") { open(.privacy) }
                SpotLinkRow(title: "Sign-in profiles", value: model.profiles.label(for: model.profiles.preferredID)) { open(.profiles) }
                SpotLinkRow(title: "Passwords") { open(.passwords) }
            }
            category("Tabs and websites", step: 3) {
                SpotLinkRow(title: "Tabs & Spaces", value: model.archiveAfter == .never ? "Keep open"
                            : "Archive " + model.archiveAfter.title.lowercased()) { open(.tabs) }
                SpotLinkRow(title: "Websites", value: websitesSummary) { open(.websites) }
            }
            category("On this device", step: 4) {
                SpotLinkRow(title: "Downloads", subtitle: "Choose where files are saved") { open(.downloads) }
                SpotLinkRow(title: "Advanced", subtitle: "Launch, backups and performance") { open(.advanced) }
                SpotLinkRow(title: "About") { open(.about) }
            }
            Text("Poyolu for iPhone")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.4))
                .padding(.vertical, 22)
                .skyRise(5)
        }
    }

    private func category<Content: View>(_ title: String, step: Int,
                                         @ViewBuilder rows: () -> Content) -> some View {
        VStack(spacing: 0) {
            SpotLabel(title)
                .accessibilityAddTraits(.isHeader)
            SpotGroup { rows() }
        }
        .skyRise(step)
    }

    private var websitesSummary: String {
        switch (model.darkPagesEverywhere, model.httpsOnly) {
        case (true, true): "Dark, HTTPS only"
        case (true, false): "Dark pages"
        case (false, true): "HTTPS only"
        case (false, false): "Default"
        }
    }

    private var customSubtitle: String {
        let spotlight = background == StartBackground.spotlight.rawValue
        var text = spotlight ? "Spotlight" : "Haze"
        if !spotlight && followTab { text += ", follows your tab" }
        let preset = model.toolbar.matchingPreset?.title.lowercased() ?? "custom"
        return text + ", \(preset) bar"
    }
}

/// A small picture of a start-page background.
struct BackgroundPreview: View {
    let spotlight: Bool
    var cornerRadius: CGFloat = 24
    var palette: (UIColor, UIColor, UIColor)? = nil
    @AppStorage(StartLook.paletteKey) private var paletteName = HazePalette.amber.rawValue

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            ZStack {
                if spotlight {
                    EllipticalGradient(
                        stops: [.init(color: .white, location: 0),
                                .init(color: Color(white: 0.894), location: 0.13),
                                .init(color: Color(white: 0.604), location: 0.28),
                                .init(color: Color(white: 0.22), location: 0.48),
                                .init(color: Color(white: 0.043), location: 0.70),
                                .init(color: .black, location: 1)],
                        center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
                        .frame(width: w * 1.35 * 2, height: h * 0.72 * 2)
                        .position(x: w / 2, y: -h * 0.1)
                } else {
                    let colors = palette ?? (HazePalette(rawValue: paletteName) ?? .amber).colors
                    Color(red: 0.078, green: 0.067, blue: 0.059)
                    glow(Color(uiColor: colors.0), at: CGPoint(x: w * 0.1, y: h * 0.66), size: CGSize(width: w * 1.4, height: h * 0.9))
                    glow(Color(uiColor: colors.1).opacity(0.8), at: CGPoint(x: w * 0.92, y: h * 0.06), size: CGSize(width: w * 1.3, height: h * 0.8))
                    LinearGradient(stops: [.init(color: .clear, location: 0.38),
                                           .init(color: Color(uiColor: colors.2).opacity(0.4), location: 0.5),
                                           .init(color: .clear, location: 0.62)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    glow(.black, at: CGPoint(x: w * 0.9, y: h), size: CGSize(width: w * 1.6, height: h * 1.2))
                }
            }
            .frame(width: w, height: h)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(.white.opacity(0.25), lineWidth: 0.6))
    }

    private func glow(_ color: Color, at point: CGPoint, size: CGSize) -> some View {
        EllipticalGradient(colors: [color, color.opacity(0)], center: .center,
                           startRadiusFraction: 0, endRadiusFraction: 0.35)
            .frame(width: size.width, height: size.height)
            .position(point)
    }
}

// MARK: - Search engine

private struct EnginePane: View {
    @Environment(BrowserModel.self) private var model
    let back: () -> Void

    var body: some View {
        SpotPane(title: "Search engine", back: back) {
            SpotGroup {
                ForEach(SearchEngine.allCases.filter { $0 != .custom }, id: \.self) { engine in
                    SettingsChoiceRow(title: engine.displayName, selected: model.settings.searchEngine == engine) {
                        model.updateSettings { $0.searchEngine = engine }
                    }
                }
            }
            SpotCustomSearchEditor().padding(.top, 14)
        }
    }
}

// MARK: - Tabs

/// Archive untouched tabs after a while (per Space), and the archive.
private struct TabsPane: View {
    @Environment(BrowserModel.self) private var model
    let back: () -> Void

    var body: some View {
        SpotPane(title: "Tabs & Spaces", back: back) {
            SpotLabel("Tab overview")
            SpotTabOrganizerSettings()
            SpotLabel("Archive tabs")
            SpotGroup {
                ForEach(BrowserModel.ArchiveAfter.allCases) { option in
                    SettingsChoiceRow(title: option.title, selected: model.archiveAfter == option) {
                        model.archiveAfter = option
                    }
                }
            }
            Text("Tabs you haven't looked at for this long move to their Space's archive. Pinned tabs, the current tab and Private tabs stay.")
                .font(.system(size: 13))
                .foregroundStyle(Spot.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            ForEach(model.spaces.spaces) { space in
                let archived = model.archived(in: space.id)
                if !archived.isEmpty {
                    SpotLabel("Archived in \(space.name)")
                    SpotGroup {
                        ForEach(archived.prefix(50)) { item in
                            Button {
                                model.restoreArchived(item)
                                withAnimation(Spot.motion) { model.isShowingSettings = false }
                            } label: {
                                SpotRow(title: item.title.isEmpty ? AddressResolver.displayHost(for: item.url) : item.title,
                                        subtitle: AddressResolver.displayHost(for: item.url)) {
                                    Image(systemName: "arrow.uturn.backward")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.5))
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) { model.deleteArchived(item) } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                        Button {
                            model.clearArchive(in: space.id)
                        } label: {
                            Text("Clear Archive")
                                .font(.system(size: 16))
                                .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.38))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - Websites

private struct WebsitesPane: View {
    @Environment(BrowserModel.self) private var model
    let open: (SettingsPane) -> Void
    let back: () -> Void

    var body: some View {
        SpotPane(title: "Websites", back: back) {
            SpotGroup {
                SpotToggleRow(title: "Dark pages",
                              subtitle: "Darken sites that have no dark look of their own",
                              isOn: model.darkPagesEverywhere) { on in model.darkPagesEverywhere = on }
                SpotToggleRow(title: "HTTPS-only mode",
                              subtitle: "Use secure connections, and ask before an insecure site",
                              isOn: model.httpsOnly) { on in model.httpsOnly = on }
                SpotToggleRow(title: "Picture in Picture on leaving",
                              subtitle: "A playing video keeps going in a small window when you leave Poyolu",
                              isOn: model.autoPictureInPicture) { on in model.autoPictureInPicture = on }
            }
            SpotLabel("Dark page shade")
            SpotGroup {
                ForEach(DarkShade.allCases) { shade in
                    SettingsChoiceRow(title: shade.title,
                                      subtitle: shade == .black ? "True black, for OLED screens" : "Dark gray, like the system's dark mode",
                                      selected: model.darkShade == shade) {
                        model.darkShade = shade
                    }
                }
            }
            SpotLabel("Site data")
            SpotGroup {
                SpotLinkRow(title: "Automatically clear site data",
                            subtitle: "Choose sites from a sign-in profile") { open(.profiles) }
            }
            SpotLabel("Page tools")
            Text("While viewing a site, open the ··· menu for Reader, Translate Page, Hide Distracting Items and desktop layout options. Available tools depend on the page.")
                .font(.system(size: 13))
                .foregroundStyle(Spot.secondary)
                .padding(.horizontal, 16)
                .padding(.top, 8)
        }
    }
}

// MARK: - Privacy

private struct PrivacyPane: View {
    @Environment(BrowserModel.self) private var model
    let open: (SettingsPane) -> Void
    let back: () -> Void

    var body: some View {
        SpotPane(title: "Privacy and blocking", back: back) {
            PrivacyPresetPicker()
            SpotLabel("Content blocking")
            SpotGroup {
                SpotToggleRow(title: "Content blocking", subtitle: "Block trackers and ads on every site",
                              isOn: model.settings.contentBlocking) { on in
                    model.updateSettings { $0.contentBlocking = on }
                }
                SpotLinkRow(title: "Protection & filter lists", value: model.settings.protectionMode.rawValue.capitalized) { open(.filters) }
                SpotLinkRow(title: "Privacy Report", subtitle: "Trackers blocked in the last 7 days",
                            value: "\(model.privacyReport.weekTotal())") { open(.privacyReport) }
            }
            SpotLabel("Tracking protection")
            SpotGroup {
                SpotToggleRow(title: "Clean links", subtitle: "Remove tracking bits like utm_ from links you open, copy and share",
                              isOn: model.cleanLinks) { on in
                    model.cleanLinks = on
                }
                SpotToggleRow(title: "Close cookie banners", subtitle: "Reject cookies where a site lets you, and hide the banner",
                              isOn: model.dismissCookieBanners) { on in
                    model.dismissCookieBanners = on
                }
                SpotLinkRow(title: "Secure DNS", subtitle: "Encrypted lookups through a provider you pick",
                            value: model.secureDNS.provider == .off ? "Off" : model.secureDNS.provider.name) { open(.secureDNS) }
            }
            SpotLabel("Links to other apps")
            SpotGroup {
                ForEach(ExternalAppSetting.allCases, id: \.self) { setting in
                    SettingsChoiceRow(title: setting.displayName, selected: model.settings.externalApps == setting) {
                        model.updateSettings { $0.externalApps = setting }
                    }
                }
            }
            SpotLabel("Private browsing")
            SpotGroup {
                SpotToggleRow(title: "Lock Private tabs", subtitle: "Face ID or passcode after you leave Poyolu",
                              isOn: model.settings.lockPrivateTabs) { on in
                    model.updateSettings { $0.lockPrivateTabs = on }
                }
                SpotLinkRow(title: "Private sign-ins", value: "\(model.privateSignIns.sites.count)") { open(.privateSignIns) }
            }
            Text("Private tabs never appear in history, backups or restored tabs.")
                .font(.system(size: 13))
                .foregroundStyle(Spot.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 8)
        }
    }


}

// MARK: - Customize

private struct CustomizePane: View {
    @Environment(BrowserModel.self) private var model
    @AppStorage(StartLook.backgroundKey) private var background = StartBackground.haze.rawValue
    @AppStorage(StartLook.followTabKey) private var followTab = true
    @AppStorage(StartLook.paletteKey) private var palette = HazePalette.amber.rawValue
    @AppStorage(StartLook.grainKey) private var grain = true
    @AppStorage(StartLook.driftKey) private var drift = true
    @AppStorage(StartLook.welcomeKey) private var welcome = true
    @AppStorage(StartLook.tabsStripKey) private var tabsStrip = false
    let open: (SettingsPane) -> Void
    let back: () -> Void

    private var isHaze: Bool { background != StartBackground.spotlight.rawValue }

    var body: some View {
        SpotPane(title: "Customize", back: back) {
            SpotLabel("Background", top: 18)
            HStack(spacing: 12) {
                tile(.haze)
                tile(.spotlight)
            }
            Color.clear.frame(height: 16)
            SpotGroup {
                if isHaze {
                    SpotToggleRow(title: "Match current tab", subtitle: "Colors follow the page you are on",
                                  isOn: followTab) { on in withAnimation(Spot.motion) { followTab = on } }
                    if !followTab {
                        HStack(spacing: 10) {
                            ForEach(HazePalette.allCases) { item in
                                let colors = item.colors
                                Button {
                                    palette = item.rawValue
                                } label: {
                                    Circle()
                                        .fill(LinearGradient(colors: [Color(uiColor: colors.1), Color(uiColor: colors.0)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .frame(width: 34, height: 34)
                                        .padding(2)
                                        .overlay(Circle().strokeBorder(.white, lineWidth: palette == item.rawValue ? 2 : 0))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.rawValue.capitalized)
                                .accessibilityAddTraits(palette == item.rawValue ? .isSelected : [])
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 60)
                    }
                    SpotToggleRow(title: "Drift", isOn: drift) { drift = $0 }
                }
                SpotToggleRow(title: "Film grain", isOn: grain) { grain = $0 }
            }
            SpotLabel("Start page")
            SpotGroup {
                SpotToggleRow(title: "Welcome title", isOn: welcome) { welcome = $0 }
                SpotToggleRow(title: "Open tabs", subtitle: "Show tilted tab cards on the start page",
                              isOn: tabsStrip) { tabsStrip = $0 }
            }
            SpotLabel("Navigation bar")
            SpotGroup {
                SpotLinkRow(title: "Customize navigation bar", subtitle: NavigationBarPane.summary(model.toolbar)) {
                    open(.toolbar)
                }
            }
        }
    }

    private func tile(_ kind: StartBackground) -> some View {
        let on = background == kind.rawValue
        return Button {
            withAnimation(Spot.motion) { background = kind.rawValue }
        } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .top) {
                    BackgroundPreview(spotlight: kind == .spotlight)
                    // A tiny welcome title and search bar.
                    RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.85))
                        .frame(height: 12).padding(.horizontal, 44).padding(.top, 86)
                    RoundedRectangle(cornerRadius: 13).fill(.white.opacity(0.18))
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(.white.opacity(0.3), lineWidth: 0.5))
                        .frame(height: 26).padding(.horizontal, 14).padding(.top, 120)
                }
                .frame(height: 220)
                .overlay(
                    RoundedRectangle(cornerRadius: 27, style: .continuous)
                        .strokeBorder(.white, lineWidth: on ? 3 : 0)
                        .padding(-3)
                )
                Text(kind.title).font(.system(size: 15, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Navigation bar

private struct NavigationBarPane: View {
    @Environment(BrowserModel.self) private var model
    let back: () -> Void

    static func summary(_ toolbar: ToolbarConfig) -> String {
        (toolbar.matchingPreset?.title ?? "Custom") + ", " + (toolbar.twoRows ? "two rows, " : "")
            + (toolbar.barPosition == .top ? "top" : "bottom")
    }

    private var toolbar: ToolbarConfig { model.toolbar }

    var body: some View {
        SpotPane(title: "Navigation bar", back: back) {
            Color.clear.frame(height: 16)
            preview
            SpotLabel("Layout")
            SpotSegments(options: ToolbarConfig.Preset.allCases.map { (Optional($0), $0.title) },
                         selection: toolbar.matchingPreset) { preset in
                if let preset { model.toolbar.apply(preset) }
            }
            Color.clear.frame(height: 10)
            SpotSegments(options: [(false, "One row"), (true, "Two rows")], selection: toolbar.twoRows) {
                model.toolbar.twoRows = $0
            }
            SpotLabel("Buttons")
            SpotGroup {
                ForEach(Array(order.enumerated()), id: \.element) { index, kind in
                    buttonRow(kind, first: index == 0)
                }
            }
            SpotLabel("Address shows")
            SpotSegments(options: AddressDisplay.allCases.map { ($0, $0.title) }, selection: toolbar.address) {
                model.toolbar.address = $0
            }
            SpotLabel("Position")
            SpotSegments(options: BarPosition.allCases.map { ($0, $0.title) }, selection: toolbar.barPosition) {
                model.toolbar.barPosition = $0
            }
            SpotLabel("Gestures")
            SpotGroup {
                cycleRow("Swipe bar sideways", value: toolbar.sideSwipeAction.title) {
                    model.toolbar.sideSwipeAction = next(toolbar.sideSwipeAction)
                }
                cycleRow("Double-tap address", value: (toolbar.doubleTap ?? .disabled).rawValue) {
                    model.toolbar.doubleTap = next(toolbar.doubleTap ?? .disabled)
                }
                cycleRow("Swipe bar down", value: (toolbar.swipeDown ?? .disabled).rawValue) {
                    model.toolbar.swipeDown = next(toolbar.swipeDown ?? .disabled)
                }
                cycleRow("Swipe bar up", value: toolbar.upSwipeAction.title) {
                    model.toolbar.upSwipeAction = next(toolbar.upSwipeAction)
                }
                cycleRow("Hold the address", value: toolbar.holdAction.title) {
                    model.toolbar.holdAction = next(toolbar.holdAction)
                }
            }
            SpotLabel("Look")
            SpotGroup {
                SpotToggleRow(title: "Match site color", subtitle: "Tint the bar to the page you are on",
                              isOn: toolbar.matchesSiteColor) { model.toolbar.matchesSiteColor = $0 }
                SpotToggleRow(title: "Shrink while scrolling", subtitle: "Comes back when you scroll up",
                              isOn: model.settings.hideToolbarOnScroll) { on in
                    model.updateSettings { $0.hideToolbarOnScroll = on }
                }
                SpotSegments(options: [(false, "Clear glass"), (true, "Tinted glass")],
                             selection: toolbar.darkGlass) { model.toolbar.darkGlass = $0 }
                    .padding(.horizontal, 2)
                    .padding(.vertical, 2)
            }
            SpotLabel("Per-site")
            SpotGroup {
                if model.siteBars.isEmpty {
                    Text("No sites have their own bar settings yet. Set them from the ··· menu on any site.")
                        .font(.system(size: 13))
                        .foregroundStyle(Spot.secondary)
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 60)
                } else {
                    ForEach(model.siteBars.keys.sorted(), id: \.self) { site in
                        SpotRow(title: site, subtitle: describe(model.siteBars[site] ?? SiteBar())) {
                            Button("Reset") {
                                withAnimation(Spot.motion) { model.siteBars[site] = nil }
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(Capsule().fill(.white.opacity(0.12)))
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    /// The bar's choices in their order (address and More included).
    private var order: [ToolbarItemKind] {
        toolbar.entries.map(\.kind).filter { ToolbarItemKind.barChoices.contains($0) }
    }

    private func buttonRow(_ kind: ToolbarItemKind, first: Bool) -> some View {
        let onBar = toolbar.placement(of: kind) == .island
        return HStack(spacing: 10) {
            Button {
                withAnimation(Spot.motion) { model.toolbar.moveUp(kind) }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(first ? 0.25 : 1)
            .disabled(first)
            .accessibilityLabel("Move \(kind.barTitle) up")
            Text(kind.barTitle).font(.system(size: 16))
            Spacer(minLength: 8)
            if kind.isLocked {
                Text("Always on bar")
                    .font(.system(size: 13))
                    .foregroundStyle(Spot.secondary)
                    .padding(.trailing, 8)
            } else {
                HStack(spacing: 2) {
                    placeButton("Bar", on: onBar) {
                        guard !onBar else { return }
                        // The address and four buttons fill the bar.
                        if toolbar.barKinds.count >= 5 {
                            model.showToast("The bar holds five buttons at most")
                        } else {
                            model.toolbar.setPlacement(.island, for: kind)
                        }
                    }
                    placeButton("Menu", on: !onBar) { model.toolbar.setPlacement(.menu, for: kind) }
                }
                .padding(3)
                .background(Capsule().fill(.white.opacity(0.08)))
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(minHeight: 52)
    }

    private func placeButton(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) { action() }
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(on ? .white.opacity(0.22) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func cycleRow(_ title: String, value: String, next: @escaping () -> Void) -> some View {
        Button {
            withAnimation(Spot.motion) { next() }
        } label: {
            SpotRow(title: title) {
                Text(value)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Spot.accent)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Spot.accent)
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(value)
        .accessibilityHint("Changes to the next choice")
    }

    private func next<T: CaseIterable & Equatable>(_ value: T) -> T where T.AllCases == [T] {
        let all = T.allCases
        let index = all.firstIndex(of: value) ?? 0
        return all[(index + 1) % all.count]
    }

    private func describe(_ bar: SiteBar) -> String {
        var parts: [String] = []
        if let tint = bar.tint { parts.append(tint ? "Site color on" : "Site color off") }
        if let shrink = bar.shrink { parts.append(shrink ? "Shrinks" : "Never shrinks") }
        return parts.joined(separator: ", ")
    }

    /// A light page with the bar laid out on it, as it will look.
    private var preview: some View {
        GeometryReader { proxy in
            let width = proxy.size.width - 24
            let layout = SpotBarLayout(width: width, kinds: toolbar.barKinds, twoRows: toolbar.twoRows)
            let top = toolbar.barPosition == .top
            ZStack(alignment: .topLeading) {
                Color(red: 0.957, green: 0.945, blue: 0.918)
                VStack(alignment: .leading, spacing: 9) {
                    Capsule().fill(Color(red: 0.165, green: 0.149, blue: 0.129)).frame(width: (width - 42) * 0.7, height: 12)
                    Capsule().fill(Color(red: 0.812, green: 0.784, blue: 0.733)).frame(height: 8)
                    Capsule().fill(Color(red: 0.812, green: 0.784, blue: 0.733)).frame(width: (width - 42) * 0.85, height: 8)
                }
                .frame(width: width - 42, alignment: .leading)
                .offset(x: 18, y: top ? (toolbar.twoRows ? 120 : 76) : 22)
                ForEach(toolbar.barKinds, id: \.self) { kind in
                    let pill = kind == .pill
                    let y: CGFloat = toolbar.twoRows
                        ? (pill ? (top ? 12 : 64) : (top ? 62 : 114))
                        : (top ? 12 : 114)
                    previewPiece(kind)
                        .frame(width: pill ? layout.pillWidth : 44, height: 44)
                        .background(Capsule().fill(toolbar.matchesSiteColor
                                                   ? Color(red: 0.35, green: 0.28, blue: 0.2).opacity(0.85)
                                                   : Color(red: 0.157, green: 0.149, blue: 0.133).opacity(0.55)))
                        .offset(x: 12 + layout.x(kind), y: y)
                }
            }
        }
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .animation(Spot.motion, value: toolbar)
        .accessibilityElement()
        .accessibilityLabel("Preview of the navigation bar")
    }

    @ViewBuilder private func previewPiece(_ kind: ToolbarItemKind) -> some View {
        switch kind {
        case .pill:
            Text(toolbar.address == .domain ? "poyolu.app" : "Welcome to Poyolu")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .foregroundStyle(.white)
        case .tabs:
            SpotTabCount(count: model.sectionTabs.count, side: 16)
                .foregroundStyle(.white)
        case .menu:
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
        default:
            Image(systemName: kind.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
        }
    }
}

// MARK: - "Same sky" opening

private struct SettingsRisenKey: EnvironmentKey {
    static let defaultValue = true
}

private struct SettingsDoneKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct SettingsMotionEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

private struct SpotGroupGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// False before the opening cascade: groups wait below, faded,
    /// and rise into place when this turns true.
    var settingsRisen: Bool {
        get { self[SettingsRisenKey.self] }
        set { self[SettingsRisenKey.self] = newValue }
    }

    var settingsDone: () -> Void {
        get { self[SettingsDoneKey.self] }
        set { self[SettingsDoneKey.self] = newValue }
    }

    var settingsMotionEnabled: Bool {
        get { self[SettingsMotionEnabledKey.self] }
        set { self[SettingsMotionEnabledKey.self] = newValue }
    }

    /// Groups drawn as frosted glass (Settings over the moving background).
    var spotGroupGlass: Bool {
        get { self[SpotGroupGlassKey.self] }
        set { self[SpotGroupGlassKey.self] = newValue }
    }
}

/// One piece of the Settings entrance cascade, each floating in a little
/// later and from a little further down than the one above it.
private struct SkyRise: ViewModifier {
    @Environment(\.settingsRisen) private var risen
    @Environment(\.settingsMotionEnabled) private var motion
    let index: Int
    let enabled: Bool

    func body(content: Content) -> some View {
        let lift: CGFloat = index < 0 ? 40 : 90 + CGFloat(index) * 30
        let shown = risen || !enabled || !motion
        let delay = 0.12 + 0.06 * Double(index + 1)
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : lift)
            .animation(motion && enabled && risen
                ? .timingCurve(0.22, 0.9, 0.24, 1, duration: 0.55).delay(delay) : nil,
                       value: risen)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }
}

private extension View {
    func skyRise(_ index: Int, enabled: Bool = true) -> some View {
        modifier(SkyRise(index: index, enabled: enabled))
    }
}


// MARK: - Privacy Report

private struct PrivacyReportPane: View {
    @Environment(BrowserModel.self) private var model
    let back: () -> Void
    @State private var confirmClear = false

    var body: some View {
        let report = model.privacyReport
        let week = report.week()
        let peak = max(week.map { $0.count }.max() ?? 0, 1)
        let top = report.topTrackers(8)
        SpotPane(title: "Privacy Report", back: back) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(report.weekTotal())")
                    .font(.system(size: 54, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText())
                Text("trackers blocked in the last 7 days")
                    .font(.system(size: 15))
                    .foregroundStyle(Spot.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.top, 18)
            SpotGroup {
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        VStack(spacing: 6) {
                            Text(day.count > 0 ? "\(day.count)" : "")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Spot.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Calendar.current.isDateInToday(day.date) ? Spot.accent : Color.white.opacity(0.35))
                                .frame(height: max(4, 120 * CGFloat(day.count) / CGFloat(peak)))
                            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Spot.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 170, alignment: .bottom)
                .padding(16)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Trackers blocked each day this week")
            }
            .padding(.top, 14)
            SpotLabel("Most blocked")
            SpotGroup {
                if top.isEmpty {
                    SpotRow(title: "Nothing blocked yet", subtitle: "Trackers show here as Poyolu blocks them") { EmptyView() }
                } else {
                    ForEach(top.indices, id: \.self) { index in
                        let item = top[index]
                        SpotRow(title: item.site) {
                            Text("\(item.count)")
                                .font(.system(size: 15).monospacedDigit())
                                .foregroundStyle(Spot.secondary)
                        }
                    }
                }
            }
            SpotGroup {
                Button { confirmClear = true } label: {
                    SpotRow(title: "Clear Privacy Report") { EmptyView() }
                        .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.4))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 22)
            Text("Counts trackers that content blocking stopped in normal tabs. Private tabs aren't counted.")
                .font(.system(size: 13))
                .foregroundStyle(Spot.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 8)
        }
        .onAppear { model.loadPrivacyReport() }
        .confirmationDialog("Clear the Privacy Report?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { model.clearPrivacyReport() }
        }
    }
}

// MARK: - Secure DNS

private struct SecureDNSPane: View {
    @Environment(BrowserModel.self) private var model
    let back: () -> Void

    var body: some View {
        let dns = model.secureDNS
        SpotPane(title: "Secure DNS", back: back) {
            SpotGroup {
                ForEach(DNSProvider.allCases) { provider in
                    SettingsChoiceRow(title: provider.name, subtitle: provider.detail, selected: dns.provider == provider) {
                        Task { await dns.choose(provider) }
                    }
                    .disabled(dns.isWorking)
                }
            }
            if let problem = dns.problem {
                Text(problem)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
            }
            if dns.provider != .off {
                SpotLabel(dns.isEnabledInSettings ? "On" : "One more step")
                SpotGroup {
                    if dns.isEnabledInSettings {
                        SpotRow(title: "Secure DNS is on", subtitle: "Every app on this iPhone uses \(dns.provider.name)") {
                            Image(systemName: "checkmark.shield.fill").foregroundStyle(Spot.switchOn)
                        }
                    } else {
                        SpotRow(title: "Turn it on in Settings",
                                subtitle: "Settings > General > VPN & Device Management > DNS, then choose Poyolu") { EmptyView() }
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        } label: {
                            SpotRow(title: "Open Settings") {
                                Image(systemName: "arrow.up.forward.app")
                                    .foregroundStyle(Spot.accent)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text("Secure DNS encrypts the lookups that turn site names into addresses, so your network can't read or change them. iOS uses it for the whole iPhone, not only Poyolu.")
                .font(.system(size: 13))
                .foregroundStyle(Spot.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.top, 10)
        }
        .task { await dns.refresh() }
    }
}

private struct PrivacyPresetPicker: View {
    @Environment(BrowserModel.self) private var model
    @AppStorage("privacy.custom") private var manual = false

    private func lists(_ strict: Bool) -> [String] {
        strict ? FilterListCatalog.all.map(\.id) : FilterListCatalog.defaultEnabledIDs
    }

    private func matches(_ strict: Bool) -> Bool {
        let settings = model.settings
        return settings.contentBlocking && settings.externalApps == .alwaysAsk &&
            model.cleanLinks && model.dismissCookieBanners && model.httpsOnly == strict &&
            Set(settings.enabledFilterLists) == Set(lists(strict))
    }

    private func apply(_ strict: Bool) {
        manual = false
        model.cleanLinks = true
        if !model.dismissCookieBanners { model.dismissCookieBanners = true }
        model.httpsOnly = strict
        model.updateSettings {
            $0.contentBlocking = true
            $0.selectProtection(strict ? .aggressive : .advanced)
            $0.externalApps = .alwaysAsk
        }
    }

    var body: some View {
        SpotLabel("Privacy preset")
        SpotGroup {
            SettingsChoiceRow(title: "Balanced", subtitle: "Advanced filtering, clean links, close banners and ask before opening apps. HTTPS-only off.",
                              selected: !manual && matches(false)) { apply(false) }
            SettingsChoiceRow(title: "Strict", subtitle: "Adds all filter lists and HTTPS-only. Some sites may break.",
                              selected: !manual && matches(true)) { apply(true) }
            SettingsChoiceRow(title: "Custom", subtitle: "Keep current protections and adjust them below.",
                              selected: manual || (!matches(false) && !matches(true))) { manual = true }
        }
    }
}
