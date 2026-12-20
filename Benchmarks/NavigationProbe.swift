// Injected only into a disposable simulator build by navigation.py.
import Foundation
import QuartzCore
import WebKit

@MainActor
enum NavigationProbe {
    static let scenarios = ["tiny", "feed", "wait80"]
    static var samples: [String] = []
    static var step = 0
    static var started = 0.0
    static var pending: URL?
    static var running = false
    static var snapshots = 0
    static var driftFrames = 0
    static var settledFrames = 0

    static func status(_ text: String) {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("probe-status.txt")
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    static func begin(_ model: BrowserModel) {
        guard !running else { return }
        running = true
        status("Waiting for blocker")
        Task { @MainActor in
            while model.blocker.ruleLists.isEmpty || model.blocker.isCompiling {
                try await Task.sleep(for: .milliseconds(100))
            }
            try await Task.sleep(for: .seconds(1))
            let before = driftFrames
            try await Task.sleep(for: .seconds(2))
            settledFrames = driftFrames - before
            status("Home ready. Starting loads")
            next(model)
        }
    }

    static func next(_ model: BrowserModel) {
        // One warm-up pass and 12 measured passes. Rotate order across passes.
        let round = step / scenarios.count
        if round == 13 {
            status("Static drift frames in 2s = \(settledFrames), settled page captures = \(snapshots)")
            let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("navigation.csv")
            try! samples.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
            return
        }
        let kind = scenarios[(step + round) % scenarios.count]
        let page = URL(string: "http://127.0.0.1:18753/\(kind)/\(round)")!
        pending = page
        status("Loading " + page.path)
        started = CACurrentMediaTime()
        model.load(page)
    }

    static func finished(_ model: BrowserModel, _ tab: WebTab) {
        let elapsed = (CACurrentMediaTime() - started) * 1000
        guard let page = pending, tab.webView.url == page else { return }
        pending = nil
        let kind = page.pathComponents[1]
        // The title KVO update may arrive after didFinish. Keep the original
        // timing boundary and verify the loaded document outside the sample.
        Task { @MainActor in
            do {
                let result = try await tab.webView.evaluateJavaScript(
                    "[location.pathname, document.title, document.querySelectorAll('main').length, document.querySelectorAll('article').length].join('|')"
                )
                let expected = page.path + "|" + kind + "|1|" + (kind == "feed" ? "1600" : "0")
                guard result as? String == expected else {
                    status("Wrong document: expected \(expected), got \(String(describing: result))")
                    return
                }
            } catch {
                status("Document validation failed: \(error)")
                return
            }
            let round = step / scenarios.count
            if round > 0 { samples.append("\(kind),\(round),\(elapsed)") }
            step += 1
            if step == 39 {
                snapshots = 0
                try await Task.sleep(for: .seconds(2))
            } else {
                try await Task.sleep(for: .milliseconds(150))
            }
            next(model)
        }
    }
}
