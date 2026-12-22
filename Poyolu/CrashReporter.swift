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
        HangWatchdog.shared.start()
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
        for payload in payloads {
            let stamp = Int(payload.timeStampEnd.timeIntervalSince1970)
            // Crashes, and hangs (the main thread stuck for a while), each
            // with the call stacks that show where.
            let kind: String
            if !(payload.crashDiagnostics ?? []).isEmpty {
                kind = "crash"
            } else if !(payload.hangDiagnostics ?? []).isEmpty {
                kind = "hang"
            } else {
                continue
            }
            let url = Self.folder.appendingPathComponent("\(kind)-\(stamp).json")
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

/// Notices when the main thread stops answering (the app freezes) and
/// writes down when, for how long, and how much memory Poyolu was using, so
/// a freeze can be traced even when iOS sends no hang report. Costs one
/// tiny check per second on a background thread.
final class HangWatchdog: @unchecked Sendable {
    static let shared = HangWatchdog()

    /// A stall at least this long is written down.
    private static let threshold: Double = 2
    private let lock = NSLock()
    private var started = false
    /// Bumped when the app leaves or returns to the foreground: a check that
    /// spans that wasn't a freeze, just iOS suspending the app.
    private var lifecycle = 0

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard !started else { return }
        started = true
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.lifecycle += 1
                self.lock.unlock()
            }
        }
        let thread = Thread { [weak self] in self?.run() }
        thread.name = "Poyolu.watchdog"
        thread.qualityOfService = .utility
        thread.start()
    }

    private func currentLifecycle() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return lifecycle
    }

    private func run() {
        while true {
            let answered = DispatchSemaphore(value: 0)
            let sent = DispatchTime.now().uptimeNanoseconds
            let phase = currentLifecycle()
            DispatchQueue.main.async { answered.signal() }
            if answered.wait(timeout: .now() + Self.threshold) == .timedOut {
                answered.wait()
                let seconds = Double(DispatchTime.now().uptimeNanoseconds - sent) / 1_000_000_000
                if currentLifecycle() == phase { record(seconds: seconds) }
            }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private func record(seconds: Double) {
        let now = Date()
        let text = """
        Poyolu froze: the main thread didn't respond for \(String(format: "%.1f", seconds)) s.
        When: \(ISO8601DateFormatter().string(from: now))
        Memory in use: \(Self.memoryFootprintMB().map { "\($0) MB" } ?? "unknown")
        Thermal state: \(ProcessInfo.processInfo.thermalState.rawValue) (0 nominal, 3 critical)
        Low Power Mode: \(ProcessInfo.processInfo.isLowPowerModeEnabled)
        """
        let url = CrashReporter.folder.appendingPathComponent("freeze-\(Int(now.timeIntervalSince1970)).txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// The memory iOS counts against Poyolu (what it uses to decide to end it).
    static func memoryFootprintMB() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return Int(info.phys_footprint / 1_048_576)
    }
}
