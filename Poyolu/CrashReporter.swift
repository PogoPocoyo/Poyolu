import Foundation
import MetricKit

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
            let text = "\(exception.name.rawValue): \(exception.reason ?? "")\n\n"
                + exception.callStackSymbols.joined(separator: "\n")
            try? text.write(to: CrashReporter.exceptionURL, atomically: true, encoding: .utf8)
        }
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
