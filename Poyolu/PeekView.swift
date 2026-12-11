import PoyoluCore
import SwiftUI

/// Quick Peek: a linked page on a floating glass card over the page's own
/// drifting colours. The original tab stays where it was. Open in New Tab
/// moves the page into a new tab of the same mode.
struct PeekView: View {
    @Environment(BrowserModel.self) private var model
    let webTab: WebTab
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: webTab.mode == .private ? "eyeglasses" : "eye")
                    Text(webTab.mode == .private ? "Private Peek" : "Quick Peek")
                }
                .scaledFont(13, weight: .semibold, relativeTo: .footnote)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .glassSurface(Capsule(), interactive: false)
                Text(titleText)
                    .scaledFont(15, relativeTo: .subheadline)
                    .lineLimit(1)
                    .foregroundStyle(Theme.inkSecondary)
                Spacer(minLength: 4)
                glassIconButton("xmark", "Close", size: 40) { model.closePeek() }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16)
            .padding(.top, 16)

            WebViewHost(webView: webTab.webView)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .trim(from: 0, to: webTab.isLoading ? max(0.02, webTab.progress) : 1)
                        .stroke(Theme.sand.opacity(webTab.isLoading ? 0.9 : 0), lineWidth: 2)
                        .animation(.easeOut(duration: 0.3), value: webTab.progress)
                        .allowsHitTesting(false)
                }
                .padding(.horizontal, 10)
                .scaleEffect(appeared ? 1 : 0.92)
                .opacity(appeared ? 1 : 0)
                .blur(radius: appeared ? 0 : 10)

            HStack(spacing: 10) {
                Button {
                    model.openPeekInTab()
                } label: {
                    Text("Open in New Tab")
                        .scaledFont(16, weight: .semibold, relativeTo: .callout)
                        .padding(.horizontal, 26)
                        .frame(height: 50)
                        .foregroundStyle(Theme.sandInk)
                        .background(Capsule().fill(Theme.sand))
                }
                .buttonStyle(SinkButtonStyle())
                if let url = webTab.url {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .scaledFont(17, weight: .medium, relativeTo: .body)
                            .foregroundStyle(Theme.ink)
                            .glassCircle(50)
                    }
                    .accessibilityLabel("Share")
                }
            }
            .padding(.bottom, 10)
        }
        .presentationDetents([.large, .medium])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(40)
        .presentationBackground {
            PageBackdrop(webTab: webTab, fallback: model.anyPageSnapshot())
                .overlay(Color.black.opacity(0.25))
        }
        .onAppear {
            withAnimation(.poyoluLand.delay(0.08)) { appeared = true }
        }
    }

    private var titleText: String {
        let title = webTab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? AddressResolver.displayHost(for: webTab.url) : title
    }
}
