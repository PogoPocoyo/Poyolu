import SwiftUI
import Translation
import WebKit

extension ReaderArticle: Identifiable {
    var id: Int { html.hashValue ^ title.hashValue }
}

/// Reader: the extracted article in a clean, script-free page, with text
/// size controls and Apple's on-device Translation for the article text.
struct ReaderView: View {
    let article: ReaderArticle
    let isPrivate: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("readerTextScale") private var textScale = 1.0
    @State private var isTranslating = false

    var body: some View {
        NavigationStack {
            ReaderWebView(html: html, isPrivate: isPrivate)
                .ignoresSafeArea(.container, edges: .bottom)
                .navigationTitle(article.siteName ?? "Reader")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetDoneButton { dismiss() }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { isTranslating = true } label: {
                            Label("Translate", systemImage: "translate")
                        }
                        Menu {
                            Button { textScale = max(0.7, textScale - 0.1) } label: { Label("Smaller Text", systemImage: "textformat.size.smaller") }
                            Button { textScale = 1.0 } label: { Label("Default Size", systemImage: "textformat") }
                            Button { textScale = min(2.0, textScale + 0.1) } label: { Label("Larger Text", systemImage: "textformat.size.larger") }
                        } label: {
                            Label("Text Size", systemImage: "textformat.size")
                        }
                    }
                }
                // Apple's Translation sheet translates the article text on device.
                // It shows the translation in its own sheet; iOS doesn't offer
                // third-party browsers in-place translation of web pages.
                .translationPresentation(isPresented: $isTranslating, text: String(article.text.prefix(20_000)))
        }
    }

    private var html: String {
        let dark = colorScheme == .dark
        let byline = article.byline.map { "<p class=\"byline\">\(escape($0))</p>" } ?? ""
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          :root { color-scheme: \(dark ? "dark" : "light"); }
          body { font: -apple-system-body; font-size: \(Int(19 * textScale))px; line-height: 1.6;
                 max-width: 42em; margin: 0 auto; padding: 24px 20px 60px;
                 background: \(dark ? "#1c1c1e" : "#fbfaf7"); color: \(dark ? "#e8e6e3" : "#1d1d1f"); }
          h1 { font-size: 1.6em; line-height: 1.25; margin-bottom: 0.2em; }
          .byline { color: #8e8e93; margin-top: 0; }
          img, figure { max-width: 100%; height: auto; }
          a { color: \(dark ? "#9fb7ff" : "#2c5bd8"); }
          pre { white-space: pre-wrap; }
          blockquote { border-left: 3px solid #8e8e93; margin-left: 0; padding-left: 1em; color: #8e8e93; }
        </style></head><body>
        <h1>\(escape(article.title))</h1>\(byline)
        \(article.html)
        </body></html>
        """
    }

    private func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// A web view with JavaScript turned off, for showing Reader content.
private struct ReaderWebView: UIViewRepresentable {
    let html: String
    let isPrivate: Bool

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isFindInteractionEnabled = true
        webView.isOpaque = false
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if context.coordinator.lastHTML != html {
            context.coordinator.lastHTML = html
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastHTML: String?
    }
}
