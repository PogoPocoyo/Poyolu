import SwiftUI
import WebKit

extension EnvironmentValues {
    @Entry var poyoluLowPower = false
}

@main
struct EdgeProbe: App {
    var body: some Scene {
        WindowGroup {
            GeometryReader { geometry in
                let safe = geometry.safeAreaInsets
                EdgeProbeView(insets: safe).ignoresSafeArea()
            }
            .preferredColorScheme(.dark)
            .persistentSystemOverlays(.visible)
        }
    }
}

struct EdgeProbeView: View {
    let insets: EdgeInsets
    @State private var snapshot: UIImage?
    var body: some View {
        GeometryReader { bounds in
            ZStack {
                Color.pink
                if let snapshot {
                    ProgressivePageEdges(snapshot: snapshot, size: bounds.size,
                                         insets: insets, monochrome: false)
                }
                Fixture(snapshot: $snapshot)
                    .clipped()
                    .padding(insets)
            }
        }
    }
}

struct Fixture: UIViewRepresentable {
    @Binding var snapshot: UIImage?
    func makeCoordinator() -> Delegate { Delegate(self) }
    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.navigationDelegate = context.coordinator
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.loadHTMLString("""
        <!doctype html><meta name="viewport" content="width=device-width">
        <style>
        body{margin:0;height:100vh;background:linear-gradient(#3283cb 10%,#192838 46%,#192838 59%,#168b78 90%);display:grid;place-items:center;font:600 22px -apple-system;color:white}
        body:before,body:after{content:"";position:fixed;left:0;right:0;height:18vh;background:repeating-linear-gradient(90deg, transparent 0px 20px, #ffffff50 20px 40px)}
        body:before{top:0}body:after{bottom:0}
        </style><body>Progressive edge test</body>
        """, baseURL: nil)
        return web
    }
    func updateUIView(_ web: WKWebView, context: Context) {}
    @MainActor final class Delegate: NSObject, WKNavigationDelegate {
        let owner: Fixture
        init(_ owner: Fixture) { self.owner = owner }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                let config = WKSnapshotConfiguration()
                config.snapshotWidth = NSNumber(value: 400 / max(1, Double(webView.traitCollection.displayScale)))
                webView.takeSnapshot(with: config) { image, _ in
                    self.owner.snapshot = image
                }
            }
        }
    }
}
