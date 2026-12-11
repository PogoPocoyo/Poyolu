import Foundation
import MetricKit
import UIKit

/// Keeps crash reports where they can be read and shared from Settings ›
/// Performance, so a crash can be traced to the line that caused it.
///
/// iOS hands crash diagnostics (with the call stack) to MetricKit on the
/// next launch after a crash. Objective-C exceptions are also written down
/// as they happen.
final class CrashReporter: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = CrashReporter()

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Poyolu/Diagnostics", isDirectory: true)
    }

    private static var exceptionURL: URL { folder.appendingPathComponent("last-exception.txt") }

    func start() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        MXMetricManager.shared.add(self)
        NSSetUncaughtExceptionHandler { exception in
            var text = "\(exception.name.rawValue): \(exception.reason ?? "")\n\n"
                + exception.callStackSymbols.joined(separator: "\n")
            // The crash happens while UIKit hands out a touch, so record
            // which gesture recognizers were holding or handling touches.
            if Thread.isMainThread {
                text += "\n\n" + MainActor.assumeIsolated { CrashReporter.gestureSnapshot() }
            }
            try? text.write(to: CrashReporter.exceptionURL, atomically: true, encoding: .utf8)
        }
    }

    /// Every gesture recognizer on screen that isn't idle, or that delays
    /// touches, with its view and where that view sits in the hierarchy.
    @MainActor
    static func gestureSnapshot() -> String {
        var lines = ["Gesture recognizers (active or delaying touches):"]
        func describe(_ view: UIView, depth: Int) {
            for recognizer in view.gestureRecognizers ?? [] {
                let delays = recognizer.delaysTouchesBegan || recognizer.delaysTouchesEnded
                guard recognizer.state != .possible || recognizer.delaysTouchesBegan else { continue }
                var path: [String] = []
                var current: UIView? = view
                while let node = current, path.count < 6 {
                    path.append(String(describing: type(of: node)))
                    current = node.superview
                }
                lines.append("- \(type(of: recognizer)) state=\(recognizer.state.rawValue) "
                    + "enabled=\(recognizer.isEnabled) delaysBegan=\(recognizer.delaysTouchesBegan) "
                    + "delaysEnded=\(recognizer.delaysTouchesEnded) delays=\(delays) "
                    + "inWindow=\(view.window != nil) view=\(path.joined(separator: " < "))")
            }
            for subview in view.subviews { describe(subview, depth: depth + 1) }
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                lines.append("Window \(type(of: window)) key=\(window.isKeyWindow)")
                describe(window, depth: 0)
            }
        }
        return lines.joined(separator: "\n")
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads where !(payload.crashDiagnostics ?? []).isEmpty {
            let stamp = Int(payload.timeStampEnd.timeIntervalSince1970)
            let url = Self.folder.appendingPathComponent("crash-\(stamp).json")
            try? payload.jsonRepresentation().write(to: url, options: .atomic)
        }
    }

    /// Saved reports, newest first.
    static func reports() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
    }
}
