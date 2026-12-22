// swiftc -O -parse-as-library PoyoluCore/Sources/PoyoluCore/*.swift Benchmarks/RuleLookup.swift -o /tmp/rules
// /tmp/rules [path to the uBlock filters list]
import Foundation

@main
enum RuleLookup {
    static func main() throws {
        let synthetic = (0..<5000).map { "d\($0).example##+js(set, sample, true)" }.joined(separator: "\n")
        let filters = FilterParser.parse(synthetic).scriptlets
        precondition(filters.count == 5000)
        run("synthetic", filters)
        if let path = CommandLine.arguments.dropFirst().first {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            run("subscription", FilterParser.parse(text).scriptlets)
        }
    }

    static func run(_ label: String, _ filters: [ScriptletFilter]) {
        let start = ProcessInfo.processInfo.systemUptime
        let index = ScriptletIndex(filters)
        let setup = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let included = filters.compactMap { $0.includeDomains.first }
        precondition(!included.isEmpty)
        let hosts = (0..<48).map { i -> String in
            if i.isMultiple(of: 2) { return "news\(i).invalid" }
            return "www." + included[(i * 101) % included.count]
        }
        for host in hosts {
            precondition(index.invocations(for: host) == ScriptletLibrary.invocations(for: host, in: filters))
        }
        func sample(_ lookup: (String) -> [ScriptletLibrary.Invocation]) -> Double {
            let start = ProcessInfo.processInfo.systemUptime
            var hits = 0
            for host in hosts { hits += lookup(host).count }
            precondition(hits > 0)
            return 1000 * (ProcessInfo.processInfo.systemUptime - start)
        }
        var original = [Double](), indexed = [Double]()
        for round in 0..<9 {
            if round.isMultiple(of: 2) { original.append(sample { ScriptletLibrary.invocations(for: $0, in: filters) }) }
            indexed.append(sample { index.invocations(for: $0) })
            if !round.isMultiple(of: 2) { original.append(sample { ScriptletLibrary.invocations(for: $0, in: filters) }) }
        }
        print("LOOKUP \(label) rules=\(filters.count) hosts=\(hosts.count) setupMS=\(setup) beforeMS=\(original) afterMS=\(indexed)")
    }
}
