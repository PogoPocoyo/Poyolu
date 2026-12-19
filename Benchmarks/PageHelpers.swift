// macOS WebKit control. A fresh user script set is installed for each navigation.
// The same process, window, data store, fixtures and WKWebView serve all variants.
import AppKit
import WebKit

@MainActor
final class Probe: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let view: WKWebView
    let window: NSWindow
    var sequence: [(String, String, Int)] = []
    var started = 0.0
    var committed = 0.0
    var step = 0
    var samples: [[String: Any]] = []
    var scripts: [String: [String]] = [:]
    let world = WKContentWorld.world(name: "PoyoluObservation")
    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let rect = NSRect(x: 0, y: 0, width: 390, height: 844)
        view = WKWebView(frame: rect, configuration: config)
        window = NSWindow(contentRect: rect, styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        view.navigationDelegate = self
        config.userContentController.add(self, contentWorld: world, name: "poyoluResources")
        for variant in ["before", "after"] {
            scripts[variant] = ["resources", "cookies"].map { kind in
                try! String(contentsOfFile: "\(variant)-\(kind).js", encoding: .utf8)
            }
        }
        let variants = ["before", "after", "bare"]
        let pages = ["tiny", "feed", "wait80"]
        for round in 0...15 {
            for i in 0..<3 {
                for j in 0..<3 {
                    sequence.append((variants[(j + round + i) % 3], pages[(i + round) % 3], round))
                }
            }
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}

    func next() {
        guard step < sequence.count else {
            let data = try! JSONSerialization.data(withJSONObject: samples)
            try! data.write(to: URL(fileURLWithPath: "helpers.json"))
            exit(0)
        }
        let (version, page, _) = sequence[step]
        let controller = view.configuration.userContentController
        controller.removeAllUserScripts()
        for script in scripts[version] ?? [] {
            controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd,
                                                  forMainFrameOnly: true, in: world))
        }
        let request = URLRequest(url: URL(string: "http://127.0.0.1:18753/\(page)/\(step)")!)
        committed = 0
        started = ProcessInfo.processInfo.systemUptime
        view.load(request)
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        committed = ProcessInfo.processInfo.systemUptime
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let end = ProcessInfo.processInfo.systemUptime
        let (version, page, round) = sequence[step]
        guard view.url?.lastPathComponent == String(step), committed >= started else { fatalError("Wrong page") }
        if round > 0 {
            samples.append(["version": version, "page": page, "round": round,
                            "commit": (committed - started) * 1000, "total": (end - started) * 1000])
        }
        step += 1
        // Give deferred scripts time to run even for the lightweight page.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.next() }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fatalError(error.localizedDescription)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fatalError(error.localizedDescription)
    }
}
@main
struct HelperBenchmark {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let probe = Probe()
        DispatchQueue.main.async { probe.next() }
        withExtendedLifetime(probe) { app.run() }
    }
}
