import PoyoluCore
import SwiftUI
import UIKit

/// Full-screen search, opened by tapping the address pill or the start
/// page's search bar. The field sits at the bottom like the bar it grew out
/// of. Nothing is suggested until you type; then the best matches from
/// Essentials, open tabs and history appear above it.
struct SearchOverlay: View {
    @Environment(BrowserModel.self) private var model
    @State private var text = ""
    @State private var appeared = false
    @FocusState private var focused: Bool

    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ZStack(alignment: .bottom) {
            backdrop
                .ignoresSafeArea()
                .onTapGesture { close() }

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if !query.isEmpty {
                            results
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 70)
                    .padding(.bottom, 12)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .foregroundStyle(Theme.ink)

                fieldRow
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            appeared = true
            focused = true
        }
    }

    /// The page you came from, deeply blurred and dimmed.
    private var backdrop: some View {
        ZStack {
            if let tab = model.selectedTab, tab.url != nil {
                Theme.canvas
                PagePicture(url: tab.url, snapshot: model.selectedWebTab?.snapshot)
                    .blur(radius: 44)
                    .scaleEffect(1.2)
                    .opacity(0.6)
                Color.black.opacity(0.35)
            } else {
                // On the start page the background stays, softly dimmed.
                Rectangle().fill(.ultraThinMaterial).opacity(0.5)
                Color.black.opacity(query.isEmpty ? 0.12 : 0.4)
            }
        }
        .animation(.poyoluFade, value: query.isEmpty)
    }

    private func close() {
        focused = false
        withAnimation(.poyoluRecede) { model.isShowingSearch = false }
    }

    private func go(_ url: URL) {
        model.load(url)
        close()
    }

    // MARK: Field

    private var fieldRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: model.selectedMode == .private ? "eyeglasses" : "magnifyingglass")
                    .scaledFont(15, weight: .semibold, relativeTo: .subheadline)
                    .opacity(0.7)
                TextField("Search or enter address", text: $text)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focused)
                    .onSubmit(submit)
                    .accessibilityLabel("Address")
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Clear")
                    .transition(.condense)
                }
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            .glassSurface(Capsule(), tint: model.selectedMode == .private ? Theme.privateTint.opacity(0.45) : nil,
                          dark: true)
            glassIconButton("xmark", "Cancel", size: 52) { close() }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        .padding(.top, 6)
        .animation(.poyoluMorph, value: text.isEmpty)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func submit() {
        guard !query.isEmpty else { return }
        model.submitAddress(query)
        close()
    }

    // MARK: Results

    private enum Hit: Identifiable {
        case pin(Pin)
        case tab(TabRecord)
        case history(HistoryEntry)

        var id: String {
            switch self {
            case .pin(let pin): "p\(pin.id)"
            case .tab(let tab): "t\(tab.id)"
            case .history(let entry): "h\(entry.id)"
            }
        }

        var url: URL? {
            switch self {
            case .pin(let pin): pin.url
            case .tab(let tab): tab.url
            case .history(let entry): entry.url
            }
        }

        var title: String {
            switch self {
            case .pin(let pin): pin.title
            case .tab(let tab): tab.displayTitle
            case .history(let entry): entry.title.isEmpty ? AddressResolver.displayHost(for: entry.url) : entry.title
            }
        }

        var symbol: String {
            switch self {
            case .pin: "pin.fill"
            case .tab: "square.on.square"
            case .history: "clock"
            }
        }
    }

    private var hits: [Hit] {
        let needle = query
        func matches(_ title: String, _ url: URL?) -> Bool {
            title.localizedCaseInsensitiveContains(needle)
                || (url?.absoluteString.localizedCaseInsensitiveContains(needle) ?? false)
        }
        var seen = Set<String>()
        var list: [Hit] = []
        func add(_ hit: Hit) {
            guard let url = hit.url, seen.insert(url.absoluteString).inserted else { return }
            list.append(hit)
        }
        let pool = model.selectedMode == .private ? model.tabs.tabs(in: .private) : model.tabs.tabs(in: .normal)
        for tab in pool where tab.id != model.tabs.selectedID && matches(tab.displayTitle, tab.url) { add(.tab(tab)) }
        for pin in model.essentials.pins where matches(pin.title, pin.url) { add(.pin(pin)) }
        if model.selectedMode == .normal {
            for entry in model.history.search(needle, limit: 12) { add(.history(entry)) }
        }
        return Array(list.prefix(8))
    }

    @ViewBuilder private var results: some View {
        let found = hits
        if !found.isEmpty {
            section("Top hits", index: 0) {
                VStack(spacing: 6) {
                    ForEach(found) { hit in
                        Button {
                            if case .tab(let tab) = hit {
                                model.select(tab.id)
                                close()
                            } else if let url = hit.url {
                                go(url)
                            }
                        } label: {
                            resultRow(symbol: hit.symbol, title: highlighted(hit.title),
                                      detail: AddressResolver.displayHost(for: hit.url), url: hit.url)
                        }
                        .buttonStyle(SinkButtonStyle())
                        .transition(.condense)
                    }
                }
            }
        }
        Button(action: submit) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .scaledFont(16, weight: .semibold, relativeTo: .callout)
                    .frame(width: 40, height: 40)
                    .glassSurface(Circle(), interactive: false)
                Text("Search \(model.settings.searchEngine.displayName) for “\(query)”")
                    .scaledFont(15, weight: .medium, relativeTo: .subheadline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .scaledFont(13, weight: .semibold, relativeTo: .footnote)
                    .opacity(0.6)
            }
            .padding(10)
            .glassSurface(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false, dark: true)
        }
        .buttonStyle(SinkButtonStyle())
    }

    private func highlighted(_ string: String) -> AttributedString {
        var attributed = AttributedString(string)
        if let range = attributed.range(of: query, options: .caseInsensitive) {
            attributed[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return attributed
    }

    // MARK: Pieces

    private func section<Content: View>(_ title: String, index: Int, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .scaledFont(12, weight: .semibold, relativeTo: .caption)
                .textCase(.uppercase)
                .tracking(1.1)
                .foregroundStyle(Theme.inkSecondary)
            content()
        }
        .cascade(index, visible: appeared)
    }

    private func resultRow(symbol: String, title: AttributedString, detail: String, url: URL?) -> some View {
        HStack(spacing: 12) {
            SiteMonogram(title: String(title.characters), url: url, size: 40)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: symbol)
                        .scaledFont(8, weight: .bold, relativeTo: .caption2)
                        .foregroundStyle(Theme.sandInk)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(Theme.sand))
                        .offset(x: 4, y: 4)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(15, relativeTo: .subheadline)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false, dark: true)
        .contentShape(Rectangle())
    }
}
