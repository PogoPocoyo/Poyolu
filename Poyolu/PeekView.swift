import PoyoluCore
import SwiftUI

/// Quick Peek: a linked page in a dismissible sheet. The original tab stays
/// where it was. Open in Tab moves the page into a new tab of the same mode.
struct PeekView: View {
    @Environment(BrowserModel.self) private var model
    @ObservedObject var webTab: WebTab

    var body: some View {
        NavigationStack {
            WebViewHost(webView: webTab.webView)
                .ignoresSafeArea(.container, edges: .bottom)
                .navigationTitle(titleText)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { model.closePeek() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Open in Tab") { model.openPeekInTab() }
                    }
                    if webTab.mode == .private {
                        ToolbarItem(placement: .principal) {
                            Label("Private Peek", systemImage: "eyeglasses")
                                .labelStyle(.titleAndIcon)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.purple)
                        }
                    }
                }
                .overlay(alignment: .top) {
                    if webTab.isLoading {
                        ProgressView(value: webTab.progress)
                            .progressViewStyle(.linear)
                    }
                }
        }
        .tint(webTab.mode == .private ? Color.purple : Color.accentColor)
        .presentationDetents([.large, .medium])
        .presentationDragIndicator(.visible)
    }

    private var titleText: String {
        let title = webTab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? AddressResolver.displayHost(for: webTab.url) : title
    }
}
