// Run the same harness against each revision's original Swift sources:
// swiftc -O -whole-module-optimization PoyoluCore/Sources/PoyoluCore/{AddressResolver,Tabs}.swift Benchmarks/TabClose.swift -o /tmp/tab-close
// /tmp/tab-close
import Dispatch
import Foundation

@main struct TabCloseBenchmark {
    static func main() {
        print("operation,tabs,median_microseconds")
        for size in [25, 100, 500, 2_000, 5_000, 10_000] {
            let tabs = (0..<size).map { TabRecord(title: "Tab \($0)", mode: $0 % 4 == 0 ? .normal : .private) }
            let selection = tabs[size / 2]
            let base = TabStore(tabs: tabs, selectedID: selection.id)
            measure("close_selected", size: size, repetitions: max(16, min(2048, 80_000 / size))) {
                var copy = base
                copy.close(selection.id)
                precondition(copy.tabs.count == size - 1 && copy.selected?.mode == selection.mode)
            }
            let privateTab = tabs.last(where: \.isPrivate)!
            let privateBase = TabStore(tabs: tabs, selectedID: privateTab.id)
            measure("close_all_private", size: size, repetitions: max(1, min(512, 12_800 / size))) {
                var copy = privateBase
                copy.closeAll(in: .private)
                precondition(copy.tabs.count == (size + 3) / 4 && copy.selected?.mode == .normal)
            }
        }
    }

    private static func measure(_ name: String, size: Int, repetitions: Int, _ run: () -> Void) {
        var samples = [Double]()
        for batch in 0..<12 {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<repetitions { run() }
            let ns = DispatchTime.now().uptimeNanoseconds - start
            if batch >= 2 { samples.append(Double(ns) / Double(repetitions) / 1_000) }
        }
        samples.sort()
        print("\(name),\(size),\((samples[4] + samples[5]) / 2)")
    }
}
