import SwiftUI
import WebKit

@main
struct EdgeProbe: App {
    var body: some Scene {
        WindowGroup {
            GeometryReader { proxy in
                Fixture(safe: proxy.safeAreaInsets).ignoresSafeArea()
            }
            .preferredColorScheme(.dark)
        }
    }
}

struct Fixture: View {
    let safe: EdgeInsets
    @State private var web = WKWebView()
    @State private var compact = false
    var body: some View {
        GeometryReader { bounds in
            let h = bounds.size.height
            let bar = CGRect(x: 16, y: h - safe.bottom - (compact ? 30 : 48),
                             width: 398, height: compact ? 30 : 48)
            let gap = PageClearance(height: h, safeTop: safe.top, safeBottom: safe.bottom,
                                    toolbar: bar, onTop: false, keyboard: 0)
            WebViewHost(webView: web, clearance: UIEdgeInsets(top: gap.top, left: 0, bottom: gap.bottom, right: 0), background: .magenta)
            Capsule().fill(.black.opacity(0.8)).frame(width: compact ? 150 : 398, height: bar.height)
                .position(x: bounds.size.width / 2, y: bar.midY)
        }
        .task {
            web.loadHTMLString("""
            <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
            <style>
            body{margin:0;height:2400px;background:#245587;color:white;font:600 18px -apple-system}
            header,footer{position:fixed;left:0;right:0;line-height:42px;text-align:center}
            header{top:0;background:#c53030}footer{bottom:0;background:#15a05f}
            article{height:100%;display:flex;flex-direction:column;justify-content:space-between}
            section{background:#d4781a;text-align:center;line-height:42px}
            </style>
            <article><section>First row</section><section>Last row</section></article>
            <header>Fixed header</header><footer>Fixed footer</footer>
            """, baseURL: nil)
            let tmp = FileManager.default.temporaryDirectory
            while !FileManager.default.fileExists(atPath: tmp.appendingPathComponent("next").path) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            compact = true
            try? await web.evaluateJavaScript("document.querySelectorAll('header,footer').forEach(e=>e.remove()); window.scrollTo(0, document.body.scrollHeight);")
            while !FileManager.default.fileExists(atPath: tmp.appendingPathComponent("reset").path) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            try? await web.evaluateJavaScript("window.scrollTo(0, 0)")
        }
    }
}
