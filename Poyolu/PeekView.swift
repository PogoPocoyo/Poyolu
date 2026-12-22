import PoyoluCore
import SwiftUI

/// Quick Peek: a linked page on a floating card over the blurred page,
/// with the same Liquid Glass controls as the rest of Poyolu. The original tab stays where it was. Open in New Tab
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
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .spotGlass(Capsule())
                Text(titleText)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 4)
                SpotCircleButton(symbol: "xmark", label: "Close", size: 40, iconSize: 14, weight: .bold) {
                    model.closePeek()
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.top, 16)

            WebViewHost(webView: webTab.webView)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .trim(from: 0, to: webTab.isLoading ? max(0.02, webTab.progress) : 1)
                        .stroke(Color.white.opacity(webTab.isLoading ? 0.9 : 0), lineWidth: 2)
                        .animation(.easeOut(duration: 0.3), value: webTab.progress)
                        .allowsHitTesting(false)
                }
                .padding(.horizontal, 10)
                .scaleEffect(appeared ? 1 : 0.92)
                .opacity(appeared ? 1 : 0)

            HStack(spacing: 10) {
                Button {
                    model.openPeekInTab()
                } label: {
                    Label("Open in New Tab", systemImage: "plus.square.on.square")
                        .font(.system(size: 16, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 12)
                        .frame(height: 50)
                        .foregroundStyle(.white)
                        .contentShape(Capsule())
                }
                .buttonStyle(SinkButtonStyle())
                .spotGlass(Capsule())
                Button { model.openPeekInTab(background: true) } label: {
                    Label("Open in Background", systemImage: "rectangle.stack.badge.plus")
                        .labelStyle(.iconOnly).frame(width: 50, height: 50)
                }.buttonStyle(SinkButtonStyle()).spotGlass(Circle())
                if let url = webTab.url {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 50, height: 50)
                            .contentShape(Circle())
                    }
                    .spotGlass(Circle())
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
                .overlay(Color.black.opacity(0.4))
        }
        .preferredColorScheme(.dark)
        .onAppear {
            withAnimation(.poyoluLand.delay(0.08)) { appeared = true }
        }
    }

    private var titleText: String {
        let title = webTab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? AddressResolver.displayHost(for: webTab.url) : title
    }
}
