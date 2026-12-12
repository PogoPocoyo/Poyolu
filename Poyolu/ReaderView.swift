import SwiftUI
import Translation
import WebKit

extension ReaderArticle: Identifiable {
    var id: Int { html.hashValue ^ title.hashValue }
}

/// The fonts Reader offers.
enum ReaderFont: String, CaseIterable, Identifiable {
    case serif, sans, rounded, mono
    var id: String { rawValue }

    var name: String {
        switch self {
        case .serif: "Serif"
        case .sans: "Sans"
        case .rounded: "Rounded"
        case .mono: "Mono"
        }
    }

    var css: String {
        switch self {
        case .serif: "'New York', ui-serif, Georgia, serif"
        case .sans: "-apple-system, system-ui, sans-serif"
        case .rounded: "ui-rounded, -apple-system, sans-serif"
        case .mono: "ui-monospace, Menlo, monospace"
        }
    }

    var design: Font.Design {
        switch self {
        case .serif: .serif
        case .sans: .default
        case .rounded: .rounded
        case .mono: .monospaced
        }
    }
}

/// How far apart Reader sets its lines.
enum ReaderSpacing: String, CaseIterable, Identifiable {
    case compact, normal, relaxed
    var id: String { rawValue }
    var lineHeight: Double {
        switch self {
        case .compact: 1.42
        case .normal: 1.6
        case .relaxed: 1.85
        }
    }
    var symbol: String {
        switch self {
        case .compact: "text.alignleft"
        case .normal: "text.justify.leading"
        case .relaxed: "line.3.horizontal"
        }
    }
    var name: String {
        switch self {
        case .compact: "Compact"
        case .normal: "Normal"
        case .relaxed: "Relaxed"
        }
    }
}

/// Reader: the extracted article in a clean, script-free page laid over the
/// start page's own background (Haze or Spotlight), with Liquid Glass
/// controls: Done, the site, text options (font and size) and Apple's
/// on-device Translation.
struct ReaderView: View {
    let article: ReaderArticle
    let isPrivate: Bool
    @Environment(\.dismiss) private var dismiss
    @AppStorage("readerTextScale") private var textScale = 1.0
    @AppStorage("readerFont") private var fontName = ReaderFont.serif.rawValue
    @AppStorage("readerSpacing") private var spacingName = ReaderSpacing.normal.rawValue
    @State private var isTranslating = false
    @State private var showsText = false

    private var font: ReaderFont { ReaderFont(rawValue: fontName) ?? .serif }
    private var spacing: ReaderSpacing { ReaderSpacing(rawValue: spacingName) ?? .normal }

    /// About 230 words a minute.
    private var minutes: Int {
        let words = article.text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        return max(1, Int((Double(words) / 230).rounded()))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                StartBackdrop()
                Color.black.opacity(0.42).ignoresSafeArea()
                ReaderWebView(html: html, css: css, isPrivate: isPrivate, topInset: proxy.safeAreaInsets.top + 64)
                    .ignoresSafeArea()
                // A soft fade under the controls, so text slides away beneath them.
                LinearGradient(colors: [.black.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: proxy.safeAreaInsets.top + 70)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                topBar
                if showsText {
                    Color.black.opacity(0.001).ignoresSafeArea()
                        .onTapGesture { withAnimation(Spot.motion) { showsText = false } }
                    textPanel
                        .padding(.top, 60)
                        .padding(.trailing, 16)
                        .frame(maxWidth: .infinity, alignment: .topTrailing)
                        .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .topTrailing)))
                }
            }
        }
        .preferredColorScheme(.dark)
        // Apple's Translation sheet translates the article text on device.
        .translationPresentation(isPresented: $isTranslating, text: String(article.text.prefix(20_000)))
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            SpotCircleButton(symbol: "xmark", label: "Close Reader", size: 44, iconSize: 16, weight: .bold) {
                dismiss()
            }
            Spacer(minLength: 0)
            Text(article.siteName ?? "Reader")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .spotGlass(Capsule())
            Spacer(minLength: 0)
            SpotCircleButton(symbol: "translate", label: "Translate", size: 44, iconSize: 16) {
                isTranslating = true
            }
            Button {
                withAnimation(Spot.motion) { showsText.toggle() }
            } label: {
                Text("Aa")
                    .font(.system(size: 17, weight: .semibold, design: font.design))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(SinkButtonStyle())
            .spotGlass(Circle())
            .accessibilityLabel("Text options")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// Font and size, in the same glass as every Poyolu menu.
    private var textPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                sizeButton("textformat.size.smaller", "Smaller text") { textScale = max(0.7, textScale - 0.1) }
                Text("\(Int((textScale * 100).rounded()))%")
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .frame(maxWidth: .infinity)
                    .onTapGesture { textScale = 1 }
                sizeButton("textformat.size.larger", "Larger text") { textScale = min(2.0, textScale + 0.1) }
            }
            .frame(height: 44)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            HStack(spacing: 6) {
                ForEach(ReaderSpacing.allCases) { option in
                    let on = option == spacing
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { spacingName = option.rawValue }
                    } label: {
                        Image(systemName: option.symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Capsule().fill(Color.white.opacity(on ? 0.2 : 0.06)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(option.name) line spacing")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(ReaderFont.allCases) { option in
                    let on = option == font
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { fontName = option.rawValue }
                    } label: {
                        VStack(spacing: 2) {
                            Text("Aa").font(.system(size: 22, weight: .semibold, design: option.design))
                            Text(option.name).font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 64)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white.opacity(on ? 0.2 : 0.06)))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(on ? 0.6 : 0), lineWidth: 1.5))
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .foregroundStyle(.white)
        .padding(12)
        .frame(width: 240)
        .spotDarkGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func sizeButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 56, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var html: String {
        let details = [article.byline, "\(minutes) min read"].compactMap { $0 }.joined(separator: " · ")
        let byline = "<p class=\"byline\">\(escape(details))</p>"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          :root { color-scheme: dark; }
          html, body { background: transparent; }
          body { max-width: 42em; margin: 0 auto; padding: 12px 22px 80px;
                 color: rgba(255,255,255,0.92); -webkit-text-size-adjust: none; }
          h1 { font-size: 1.7em; line-height: 1.2; margin: 0.2em 0 0.25em; color: #fff; }
          h2, h3 { color: #fff; }
          .byline { color: rgba(255,255,255,0.55); margin-top: 0; }
          img, figure, video { max-width: 100%; height: auto; border-radius: 14px; }
          a { color: #8fd3ff; }
          pre, code { font-family: ui-monospace, Menlo, monospace; font-size: 0.88em; }
          pre { white-space: pre-wrap; background: rgba(0,0,0,0.25); padding: 12px; border-radius: 12px; }
          blockquote { border-left: 3px solid rgba(255,255,255,0.35); margin-left: 0; padding-left: 1em;
                       color: rgba(255,255,255,0.7); }
          hr { border: none; border-top: 1px solid rgba(255,255,255,0.15); }
        </style><style id="poyolu-reader"></style></head><body>
        <h1>\(escape(article.title))</h1>\(byline)
        \(article.html)
        </body></html>
        """
    }

    /// Font, size and spacing. Changed in place (no reload), so the
    /// article keeps its place as they change.
    private var css: String {
        "body { font-family: \(font.css); font-size: \(Int(19 * textScale))px; line-height: \(spacing.lineHeight); }"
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
    let css: String
    let isPrivate: Bool
    var topInset: CGFloat = 0

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isFindInteractionEnabled = true
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if webView.scrollView.contentInset.top != topInset {
            webView.scrollView.contentInset.top = topInset
            webView.scrollView.verticalScrollIndicatorInsets.top = topInset
        }
        if context.coordinator.lastHTML != html {
            context.coordinator.lastHTML = html
            context.coordinator.lastCSS = css
            let styled = html.replacingOccurrences(of: "<style id=\"poyolu-reader\"></style>",
                                                   with: "<style id=\"poyolu-reader\">\(css)</style>")
            webView.loadHTMLString(styled, baseURL: nil)
        } else if context.coordinator.lastCSS != css {
            // Swap the style in place; the reading position stays put.
            context.coordinator.lastCSS = css
            let literal = String(data: (try? JSONEncoder().encode(css)) ?? Data(), encoding: .utf8) ?? "\"\""
            webView.evaluateJavaScript("document.getElementById('poyolu-reader').textContent = \(literal);")
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastHTML: String?
        var lastCSS: String?
    }
}
