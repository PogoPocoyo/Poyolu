// Copied to the simulator-only project by prepare-visuals.py.
import Foundation
import PoyoluCore
import UIKit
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
        case "appearance": model.settingsStart = .appearance; model.isShowingSettings = true
        case "profiles":
            guard model.saveProfiles({ _ = $0.add("Research") }) else { return }
            model.settingsStart = .profiles
            model.isShowingSettings = true
        case "downloads":
            model.downloads.seedVisualFixtures()
            model.showLibrary(.downloads)
        case "pinch":
            await checkOverview(model)
            return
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

    /// Drive the same phases as the recognizer. Real finger arbitration
    /// and simultaneous gestures still require hardware.
    static func checkOverview(_ model: BrowserModel) async {
        model.darkPagesEverywhere = true
        model.load(URL(string: "http://127.0.0.1:18543/scroll.html")!)
        guard await loadFinished(model, expected: "Scroll"), let tab = model.selectedWebTab else { return }
        let view = tab.webView
        let scroll = view.scrollView
        guard scroll.isScrollEnabled, scroll.contentSize.height > 1600 else { return }
        _ = try? await view.evaluateJavaScript("document.querySelector('input').value='kept'")
        scroll.setContentOffset(CGPoint(x: 0, y: 430), animated: false)
        try? await Task.sleep(for: .milliseconds(350))
        let origin = scroll.contentOffset
        guard origin.y > 200 else { return }
        let canvas: UIColor? = view.underPageBackgroundColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard let canvas, canvas.getRed(&red, green: &green, blue: &blue, alpha: &alpha),
              abs(red * 255 - 27) < 2, abs(green * 255 - 31) < 2, abs(blue * 255 - 38) < 2 else {
            signal("failure", "Native canvas mismatch")
            return
        }
        for (terminal, scale, commits) in [(UIGestureRecognizer.State.cancelled, CGFloat(0.65), false),
                                           (.ended, 0.99, false), (.ended, 0.64, true)] {
            tab.updateOverviewPinch(state: .began, scale: 0.98)
            tab.updateOverviewPinch(state: .changed, scale: 0.65)
            try? await Task.sleep(for: .milliseconds(150))
            guard !scroll.isScrollEnabled, tab.isPinching, !model.isShowingTabSwitcher else {
                signal("failure", "WebKit scroll was not locked during pinch")
                return
            }
            scroll.setContentOffset(CGPoint(x: 0, y: 620), animated: false)
            tab.updateOverviewPinch(state: .changed, scale: scale)
            guard abs(scroll.contentOffset.y - origin.y) < 1 else {
                signal("failure", "Scroll drift while pinching")
                return
            }
            tab.updateOverviewPinch(state: terminal, scale: scale)
            try? await Task.sleep(for: .milliseconds(650))
            let value = try? await view.evaluateJavaScript("document.querySelector('input').value") as? String
            guard scroll.isScrollEnabled, !tab.isPinching, model.isShowingTabSwitcher == commits,
                  model.selectedWebTab === tab, value == "kept", abs(scroll.contentOffset.y - origin.y) < 1 else {
                signal("failure", "Handoff lost the live page, form, scroll offset or expected mode")
                return
            }
        }
        // An old action must not reset unrelated navigation preferences.
        var config = ToolbarConfig.standard
        config.position = .top
        config.doubleTap = .paste
        guard let data = try? JSONEncoder().encode(config),
              let text = String(data: data, encoding: .utf8) else { return }
        let legacy = Data(text.replacingOccurrences(of: "Smart paste", with: "Disposable window").utf8)
        guard let decoded = try? JSONDecoder().decode(ToolbarConfig.self, from: legacy),
              decoded.doubleTap == .disabled, decoded.position == .top, decoded.entries == config.entries else { return }
        signal("ready", "Verified native canvas, scroll lock, cancel, reverse, commit, form and shortcut migration")
    }
}
