import Darwin
import Foundation
import Observation
import SwiftUI

/// Timings measured on the device, shown in Settings › Performance, so
/// speed claims can be checked on a real iPhone rather than taken on trust.
/// Times are milliseconds since iOS started Poyolu's process.
@MainActor
@Observable
final class PerformanceLog {
    static let shared = PerformanceLog()

    enum Mark: String, CaseIterable, Identifiable {
        case appInit
        case modelReady
        case firstFrame
        case blockingRestored
        case blockingCacheMiss
        case blockingCompiled
        case firstPageLoaded

        var id: String { rawValue }

        var title: String {
            switch self {
            case .appInit: "App code starts"
            case .modelReady: "Tabs and settings loaded"
            case .firstFrame: "First screen drawn"
            case .blockingRestored: "Blocking ready (from cache)"
            case .blockingCacheMiss: "Blocking cache missed"
            case .blockingCompiled: "Blocking ready (compiled)"
            case .firstPageLoaded: "First page finished loading"
            }
        }
    }

    struct PageLoad: Identifiable {
        let id = UUID()
        let host: String
        let milliseconds: Double
    }

    private(set) var marks: [Mark: Double] = [:]
    /// The most recent page loads (navigation start to finish), newest first.
    private(set) var pageLoads: [PageLoad] = []
    @ObservationIgnored private let processStart: CFAbsoluteTime

    private init() {
        processStart = Self.processStartTime() ?? CFAbsoluteTimeGetCurrent()
    }

    /// Records the first time a moment is reached in this launch.
    func mark(_ mark: Mark) {
        guard marks[mark] == nil else { return }
        marks[mark] = (CFAbsoluteTimeGetCurrent() - processStart) * 1000
    }

    func recordPageLoad(host: String, seconds: Double) {
        pageLoads.insert(PageLoad(host: host, milliseconds: seconds * 1000), at: 0)
        if pageLoads.count > 15 { pageLoads.removeLast() }
        mark(.firstPageLoaded)
    }

    /// When the kernel started this process.
    private static func processStartTime() -> CFAbsoluteTime? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, u_int(name.count), &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_starttime
        let unix = Double(start.tv_sec) + Double(start.tv_usec) / 1_000_000
        return unix - kCFAbsoluteTimeIntervalSince1970
    }
}

/// Settings › Performance: this launch's timings, measured on this device.
struct PerformanceView: View {
    private var log: PerformanceLog { PerformanceLog.shared }

    var body: some View {
        Form {
            Section {
                ForEach(PerformanceLog.Mark.allCases) { mark in
                    if let value = log.marks[mark] {
                        LabeledContent(mark.title, value: Self.format(value))
                    }
                }
            } header: {
                Text("This Launch")
            } footer: {
                Text("Measured from the moment iOS started Poyolu. \"From cache\" means the content blocker reused the rules it compiled last time instead of compiling them again.")
            }
            Section {
                let reports = CrashReporter.reports()
                if reports.isEmpty {
                    Text("No crash reports").foregroundStyle(.secondary)
                } else {
                    ForEach(reports, id: \.self) { url in
                        ShareLink(item: url) {
                            Label(url.lastPathComponent, systemImage: "ladybug")
                        }
                    }
                }
            } header: {
                Text("Crash Reports")
            } footer: {
                Text("iOS delivers a crash's report the next time Poyolu opens. Share it to show exactly where the crash happened.")
            }
            Section {
                if log.pageLoads.isEmpty {
                    Text("No pages loaded yet").foregroundStyle(.secondary)
                } else {
                    ForEach(log.pageLoads) { load in
                        LabeledContent(load.host, value: Self.format(load.milliseconds))
                    }
                }
            } header: {
                Text("Recent Page Loads")
            } footer: {
                Text("From the start of a navigation to the page finishing. Most of this is the network and WebKit, not Poyolu.")
            }
        }
        .navigationTitle("Performance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func format(_ milliseconds: Double) -> String {
        milliseconds >= 1000
            ? String(format: "%.2f s", milliseconds / 1000)
            : String(format: "%.0f ms", milliseconds)
    }
}
