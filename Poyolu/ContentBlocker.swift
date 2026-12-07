import Foundation
import Observation
import PoyoluCore
import WebKit

/// Downloads filter lists, compiles them into WebKit content rule lists and
/// provides scriptlets and the matcher used for per-page counts.
@MainActor
@Observable
final class ContentBlocker {
    struct ListStatus: Codable, Equatable {
        var lastUpdated: Date?
        var networkRules = 0
        var cosmeticRules = 0
        var scriptlets = 0
        var unsupported = 0
        var lastError: String?
    }

    private(set) var ruleLists: [WKContentRuleList] = []
    private(set) var isUpdating = false
    private(set) var isCompiling = false
    private(set) var statuses: [String: ListStatus] = [:]
    private(set) var compiledRuleCount = 0
    private(set) var lastCompileError: String?

    /// Called when the compiled rule lists change, so live tabs can swap them.
    @ObservationIgnored var onRuleListsChanged: (([WKContentRuleList]) -> Void)?

    @ObservationIgnored private var scriptletFilters: [ScriptletFilter] = []
    @ObservationIgnored private(set) var matcher: FilterMatcher?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var compileTask: Task<Void, Never>?
    @ObservationIgnored private var compiledIdentifiers: [String] = []

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: statusURL),
           let saved = try? JSONDecoder().decode([String: ListStatus].self, from: data) {
            statuses = saved
        }
    }

    private var statusURL: URL { folder.appendingPathComponent("status.json") }
    private func listURL(_ id: String) -> URL { folder.appendingPathComponent("\(id).txt") }

    var lastUpdated: Date? {
        statuses.values.compactMap(\.lastUpdated).min()
    }

    func needsUpdate(enabled ids: [String]) -> Bool {
        let dates = ids.map { statuses[$0]?.lastUpdated }
        guard !dates.contains(where: { $0 == nil }) else { return true }
        return dates.compactMap { $0 }.contains { Date().timeIntervalSince($0) > 4 * 24 * 3600 }
    }

    // MARK: - Updating

    /// Downloads the enabled lists from their publishers, then recompiles.
    func update(enabled ids: [String], disabledSites: [String], blockingOn: Bool) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        let session = URLSession(configuration: .ephemeral)
        for id in ids {
            guard let info = FilterListCatalog.info(id) else { continue }
            var status = statuses[id] ?? ListStatus()
            do {
                var request = URLRequest(url: info.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
                request.setValue("text/plain", forHTTPHeaderField: "Accept")
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let text = String(data: data, encoding: .utf8), text.count > 100 else {
                    throw URLError(.badServerResponse)
                }
                try data.write(to: listURL(id), options: .atomic)
                status.lastUpdated = Date()
                status.lastError = nil
            } catch {
                status.lastError = "Couldn't download: \(error.localizedDescription)"
            }
            statuses[id] = status
        }
        saveStatuses()
        await compile(enabled: ids, disabledSites: disabledSites, blockingOn: blockingOn)
    }

    // MARK: - Compiling

    /// Parses the downloaded lists (or the starter rules) and compiles them
    /// into WebKit rule lists. Safe to call often; only the latest call wins.
    func compile(enabled ids: [String], disabledSites: [String], blockingOn: Bool) async {
        compileTask?.cancel()
        guard blockingOn else {
            ruleLists = []
            scriptletFilters = []
            matcher = nil
            compiledRuleCount = 0
            onRuleListsChanged?([])
            return
        }
        let sources: [(String, URL?)] = ids.map { ($0, listURL($0)) }
        let task = Task { [weak self] in
            guard let self else { return }
            self.isCompiling = true
            defer { self.isCompiling = false }

            let parsed = await Task.detached(priority: .utility) { () -> ([String: ParsedFilterList], ParsedFilterList) in
                var perList: [String: ParsedFilterList] = [:]
                var combined = ParsedFilterList()
                for (id, url) in sources {
                    guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                    let list = FilterParser.parse(text)
                    perList[id] = list
                    combined.append(list)
                }
                if perList.isEmpty {
                    combined = FilterParser.parse(FilterListCatalog.starterRules)
                }
                return (perList, combined)
            }.value
            if Task.isCancelled { return }

            for (id, list) in parsed.0 {
                var status = self.statuses[id] ?? ListStatus()
                status.networkRules = list.network.count
                status.cosmeticRules = list.cosmetic.count
                status.scriptlets = list.scriptlets.count
                status.unsupported = list.unsupported
                self.statuses[id] = status
            }
            self.saveStatuses()

            let combined = parsed.1
            let output = await Task.detached(priority: .utility) {
                ContentRuleCompiler.compile(combined, disabledSites: disabledSites)
            }.value
            if Task.isCancelled { return }

            let lists = await self.compileIntoWebKit(output.chunks)
            if Task.isCancelled { return }
            self.ruleLists = lists
            self.compiledRuleCount = output.ruleCount
            self.scriptletFilters = combined.scriptlets
            self.matcher = await Task.detached(priority: .utility) { FilterMatcher(filters: combined.network) }.value
            self.onRuleListsChanged?(lists)
        }
        compileTask = task
        await task.value
    }

    /// Compiles each JSON chunk. If WebKit rejects a chunk (for example an
    /// odd selector), it's split in half until the bad rules are isolated
    /// and dropped, so one bad filter can't disable blocking.
    private func compileIntoWebKit(_ chunks: [String]) async -> [WKContentRuleList] {
        guard let store = WKContentRuleListStore.default() else { return [] }
        var lists: [WKContentRuleList] = []
        var identifiers: [String] = []
        var failures = 0
        var queue: [String] = chunks
        var counter = 0
        while !queue.isEmpty {
            let json = queue.removeFirst()
            let identifier = "poyolu-\(counter)"
            counter += 1
            do {
                let list = try await Self.compile(store, identifier: identifier, json: json)
                lists.append(list)
                identifiers.append(identifier)
            } catch {
                guard let rules = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]],
                      rules.count > 1 else {
                    failures += 1
                    continue
                }
                let half = rules.count / 2
                for part in [Array(rules[..<half]), Array(rules[half...])] {
                    if let data = try? JSONSerialization.data(withJSONObject: part) {
                        queue.append(String(decoding: data, as: UTF8.self))
                    }
                }
            }
            if counter > 400 { break }
        }
        // Remove stale lists from earlier compiles.
        for old in compiledIdentifiers where !identifiers.contains(old) {
            store.removeContentRuleList(forIdentifier: old) { _ in }
        }
        compiledIdentifiers = identifiers
        lastCompileError = failures > 0 ? "\(failures) rules couldn't be used by WebKit and were skipped." : nil
        return lists
    }

    private static func compile(_ store: WKContentRuleListStore, identifier: String, json: String) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { continuation in
            store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { list, error in
                if let list {
                    continuation.resume(returning: list)
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.featureUnsupported))
                }
            }
        }
    }

    // MARK: - Lookups

    func scriptletSource(for url: URL?) -> String? {
        guard let host = url?.host, !scriptletFilters.isEmpty else { return nil }
        return PageScripts.scriptletBundle(ScriptletLibrary.invocations(for: host, in: scriptletFilters))
    }

    private func saveStatuses() {
        if let data = try? JSONEncoder().encode(statuses) {
            try? data.write(to: statusURL, options: .atomic)
        }
    }
}
