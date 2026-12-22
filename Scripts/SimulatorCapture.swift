// Copied to the simulator-only project by prepare-visuals.py.
import Foundation
import SwiftUI
import WebKit

@MainActor
enum SimulatorCapture {
    static let directory = FileManager.default.temporaryDirectory
    static func signal(_ file: String, _ text: String = "ready") {
        try? Data((text + "\n").utf8).write(to: directory.appendingPathComponent(file), options: .atomic)
    }
    static func waitForVideo() async -> Bool {
        signal("start-video")
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("recording").path) {
                try? await Task.sleep(for: .milliseconds(300))
                return true
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return false
    }
    static func loadFinished(_ model: BrowserModel, expected: String) async -> Bool {
        for _ in 0..<80 {
            try? await Task.sleep(for: .milliseconds(150))
            if let view = model.selectedWebTab?.webView, !view.isLoading,
               (try? await view.evaluateJavaScript("document.title") as? String) == expected {
                try? await Task.sleep(for: .milliseconds(500))
                return true
            }
        }
        return false
    }
    static func run(_ model: BrowserModel) async {
        let screen = ProcessInfo.processInfo.environment["CAPTURE"]
        try? await Task.sleep(for: .milliseconds(500))
        switch screen {
        case "settings", "large": model.isShowingSettings = true
        case "privacy": model.settingsStart = .privacy; model.isShowingSettings = true
        case "suggestions", "typing": model.focusAddressBar()
        case "tabs": model.showTabOverview()
        case "history": model.showLibrary(.history)
        case "dark":
            model.darkPagesEverywhere = true
            let base = URL(string: "http://127.0.0.1:18543/")!
            model.load(base.appendingPathComponent("night.html"))
            guard await loadFinished(model, expected: "Night"), await waitForVideo() else { return }
            model.load(base.appendingPathComponent("day.html"))
            guard await loadFinished(model, expected: "Day") else { return }
            model.reloadOrStop()
            guard await loadFinished(model, expected: "Day") else { return }
            model.goBack()
            guard await loadFinished(model, expected: "Night") else { return }
            model.goForward()
            guard await loadFinished(model, expected: "Day") else { return }
            _ = try? await model.selectedWebTab?.webView.evaluateJavaScript("document.body.style.backgroundColor='#141414'")
            try? await Task.sleep(for: .milliseconds(500))
            let loads = PerformanceLog.shared.pageLoads.map { String(format: "%.1f", $0.milliseconds) }
            signal("ready", "WKWebView page load times (ms) " + loads.joined(separator: ", "))
            return
        default: break
        }
        if screen == "typing" { return }
        try? await Task.sleep(for: .seconds(3))
        let elapsed = PerformanceLog.shared.marks[.firstFrame] ?? -1
        signal("ready", String(format: "First frame %.1f ms", elapsed))
    }
}
