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
        // Each page sees all six variant orders six times. Rotating both
        // indices by the same offset used to fix each page's variant order.
        let orders = [[0,1,2], [2,1,0], [1,2,0], [0,2,1], [2,0,1], [1,0,2]]
        for round in 0...36 {
            let order = orders[round % orders.count]
            for i in 0..<3 {
                for j in 0..<3 {
                    sequence.append((variants[order[j]], pages[(i + round) % 3], round))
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
        // Validate after timing. Measure work caused by extending an existing
        // feed separately from navigation, after the initial observers settle.
        Task { @MainActor in
            try await Task.sleep(for: .milliseconds(350))
            let marker = try await view.evaluateJavaScript(
                "[document.title, document.querySelectorAll('article').length].join('|')"
            )
            precondition(marker as? String == page + (page == "feed" ? "|1600" : "|0"))
            if page == "feed" && round <= 6 {
                let code = """
                const feed = document.createElement('section');
                document.querySelector('main').appendChild(feed);
                await new Promise(resolve => setTimeout(resolve, 350));
                let scans = 0, sections = 0;
                const query = document.querySelectorAll.bind(document);
                const one = document.querySelector.bind(document);
                const local = feed.querySelectorAll.bind(feed);
                document.querySelectorAll = s => { scans++; return query(s); };
                document.querySelector = s => { scans++; return one(s); };
                feed.querySelectorAll = s => { sections++; return local(s); };
                for (let i = 0; i < 512; i++) feed.append(document.createElement('span'));
                const banner = document.createElement('div');
                banner.id = 'onetrust-banner-sdk';
                banner.textContent = 'Cookie notice';
                feed.append(banner);
                await new Promise(resolve => setTimeout(resolve, 500));
                return [scans, sections, banner.style.display === 'none' ? 1 : 0];
                """
                let result = try await view.callAsyncJavaScript(code, arguments: [:], in: nil, contentWorld: world)
                guard let counts = result as? [Int], counts.count == 3 else { fatalError("No scan counts") }
                if round > 0 {
                    print("SCANS \(version) \(round) \(counts)")
                }
            }
            self.next()
        }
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
