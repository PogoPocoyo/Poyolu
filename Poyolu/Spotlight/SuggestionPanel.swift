import SwiftUI

/// Identity and action are independent of the label, including the live query
/// and calculator answer. Destinations have already been deduplicated by URL.
struct SpotSuggestion: Identifiable {
    enum ID: Hashable {
        case search, calculator, commands, clipboard
        case destination(URL), command(String), setting(String)
    }
    let id: ID
    let title: String
    let subtitle: String
    let url: URL?
    let symbol: String
    let color: Color
    var privateTabID: UUID? = nil
    var answer: String? = nil
    var run: (() -> Void)? = nil
}

struct SuggestionPanel: View {
    let rows: [SpotSuggestion]
    let query: String
    let onTop: Bool
    let available: CGFloat
    let select: (SpotSuggestion) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.poyoluLowPower) private var saving
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 52
    @ScaledMetric(relativeTo: .footnote) private var header: CGFloat = 32
    @State private var scrolled = false
    private var simple: Bool { reduced || saving }

    var body: some View {
        let ids = rows.map(\.id)
        let room = max(0, available - header - 12)
        let height = min(CGFloat(rows.count) * rowHeight, room)
        VStack(alignment: .leading, spacing: 0) {
            Text(query.hasPrefix(">") ? "Commands" : "Suggestions")
                .font(PoyoluTypography.section)
                .foregroundStyle(Spot.label)
                .padding(.horizontal, PoyoluSpacing.screen)
                .frame(height: header)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView {
                    // Results are bounded (including commands). Keep every row
                    // mounted while the panel resizes, even at its clipped edge.
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            result(row)
                                .transition(PoyoluMotion.result(fromTop: onTop, simplified: simple))
                        }
                    }
                    .animation(simple ? PoyoluMotion.fade : PoyoluMotion.rearrange, value: ids)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 1 } action: { _, moved in
                    scrolled = moved
                }
                .onChange(of: query) { _, _ in
                    if scrolled, let first = rows.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
            .frame(height: height)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipShape(PoyoluSurfaces.panel)
        .spotDarkGlass(PoyoluSurfaces.panel)
        // Keep the anchor and panel in the same animation transaction.
        // Otherwise the parent jumps to the new origin while the old rows
        // still have their full height, briefly covering the address field.
        .frame(height: available, alignment: onTop ? .top : .bottom)
        .animation(simple ? nil : PoyoluMotion.resize, value: height)
        .clipped()
        .accessibilityIdentifier("address.suggestions")
    }

    private func result(_ row: SpotSuggestion) -> some View {
        Button { select(row) } label: {
            HStack(spacing: 12) {
                if case .destination(let url) = row.id {
                    SiteIcon(url: url, size: 30, privateTabID: row.privateTabID)
                } else {
                    SpotIconSquare(symbol: row.symbol, color: row.color)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(PoyoluTypography.result).lineLimit(1)
                    Text(row.subtitle).font(PoyoluTypography.secondary)
                        .foregroundStyle(Spot.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PoyoluSpacing.row)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PoyoluControls())
        .accessibilityLabel(Text(row.title))
        .accessibilityValue(Text(row.subtitle))
    }
}
