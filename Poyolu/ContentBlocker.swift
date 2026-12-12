import Foundation
import Observation
import PoyoluCore
import WebKit

/// Downloads filter lists, compiles them into WebKit content rule lists and
/// provides scriptlets and the matcher used for per-page counts.
///
/// Compiling ~100,000 filters into WebKit's format takes seconds, so the
/// compiled lists are kept in WebKit's store with a fingerprint of what
/// went into them. At launch, if the fingerprint still matches, the lists
/// are looked up (milliseconds) instead of rebuilt. Sites where blocking is
/// off aren't compiled in: those pages just load without the lists (see
/// WebTab), so switching blocking off for a site is instant.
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
    /// Called when the tracker-count matcher becomes available.
    @ObservationIgnored var onMatcherReady: (() -> Void)?

    @ObservationIgnored private var scriptletFilters: [ScriptletFilter] = []
    @ObservationIgnored private(set) var matcher: FilterMatcher?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var compileTask: Task<Void, Never>?
    @ObservationIgnored private var compiledIdentifiers: [String] = []
    @ObservationIgnored private var matcherTask: Task<Void, Never>?

    /// Bump when the parser or compiler changes what they produce.
    static let compilerVersion = "2"

    private struct CompiledManifest: Codable {
        var fingerprint: String
        var identifiers: [String]
        var ruleCount: Int
        var failures: Int
    }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: statusURL),
           let saved = try? JSONDecoder().decode([String: ListStatus].self, from: data) {
            statuses = saved
        }
    }

    private var statusURL: URL { folder.appendingPathComponent("status.json") }
    private var manifestURL: URL { folder.appendingPathComponent("compiled.json") }
    private var scriptletsURL: URL { folder.appendingPathComponent("scriptlets.json") }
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
    func update(enabled ids: [String], blockingOn: Bool) async {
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
                // Checked and written off the main thread: lists are megabytes,
                // and counting a String's characters walks all of it.
                let destination = listURL(id)
                let valid = try await Task.detached(priority: .utility) { () throws -> Bool in
                    guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count > 100,
                          String(data: data, encoding: .utf8) != nil else { return false }
                    try data.write(to: destination, options: .atomic)
                    return true
                }.value
                guard valid else { throw URLError(.badServerResponse) }
                status.lastUpdated = Date()
                status.lastError = nil
            } catch {
                status.lastError = "Couldn't download: \(error.localizedDescription)"
            }
            statuses[id] = status
        }
        saveStatuses()
        await compile(enabled: ids, blockingOn: blockingOn)
    }

    // MARK: - Compiling

    /// What the compiled lists were built from: the compiler, the enabled
    /// lists and each downloaded file's size and date.
    private func fingerprint(enabled ids: [String]) -> String {
        var parts = ["v\(Self.compilerVersion)"]
        for id in ids {
            let attributes = try? FileManager.default.attributesOfItem(atPath: listURL(id).path)
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? -1
            let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            parts.append("\(id):\(size):\(Int(date))")
        }
        return parts.joined(separator: "|")
    }

    /// Loads the lists compiled at an earlier launch, if they still match the
    /// enabled lists. Returns false when they need compiling.
    func restoreCompiled(enabled ids: [String], blockingOn: Bool) async -> Bool {
        guard blockingOn else {
            await compile(enabled: ids, blockingOn: false)
            return true
        }
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(CompiledManifest.self, from: data),
              manifest.fingerprint == fingerprint(enabled: ids), !manifest.identifiers.isEmpty,
              let store = WKContentRuleListStore.default() else { return false }
        var lists: [WKContentRuleList] = []
        for identifier in manifest.identifiers {
            guard let list = await Self.lookUp(store, identifier: identifier) else { return false }
            lists.append(list)
        }
        let scriptlets = (try? Data(contentsOf: scriptletsURL))
            .flatMap { try? JSONDecoder().decode([ScriptletFilter].self, from: $0) } ?? []
        compiledIdentifiers = manifest.identifiers
        ruleLists = lists
        scriptletFilters = scriptlets
        compiledRuleCount = manifest.ruleCount
        lastCompileError = manifest.failures > 0 ? "\(manifest.failures) rules couldn't be used by WebKit and were skipped." : nil
        onRuleListsChanged?(lists)
        return true
    }

    /// Builds the matcher used for the tracker counts in the background. Only
    /// needed after lists were restored from the cache.
    func prepareMatcher(enabled ids: [String]) {
        guard matcher == nil, matcherTask == nil else { return }
        let sources = ids.map { listURL($0) }
        matcherTask = Task { [weak self] in
            let built = await Task.detached(priority: .background) { () -> FilterMatcher in
                var combined: [NetworkFilter] = []
                for url in sources {
                    guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                    combined += FilterParser.parse(text).network
                }
                if combined.isEmpty { combined = FilterParser.parse(FilterListCatalog.starterRules).network }
                return FilterMatcher(filters: combined)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.matcherTask = nil
            if self.matcher == nil {
                self.matcher = built
                self.onMatcherReady?()
            }
        }
    }

    /// Parses the downloaded lists (or the starter rules) and compiles them
    /// into WebKit rule lists. Safe to call often; only the latest call wins.
    func compile(enabled ids: [String], blockingOn: Bool) async {
        compileTask?.cancel()
        matcherTask?.cancel()
        matcherTask = nil
        guard blockingOn else {
            ruleLists = []
            scriptletFilters = []
            matcher = nil
            compiledRuleCount = 0
            onRuleListsChanged?([])
            return
        }
        let sources: [(String, URL?)] = ids.map { ($0, listURL($0)) }
        let fingerprint = fingerprint(enabled: ids)
        // The stored lists are about to be overwritten; don't trust them until
        // this compile has finished.
        try? FileManager.default.removeItem(at: manifestURL)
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
                ContentRuleCompiler.compile(combined)
            }.value
            if Task.isCancelled { return }

            let (lists, failures) = await self.compileIntoWebKit(output.chunks)
            if Task.isCancelled { return }
            self.ruleLists = lists
            self.compiledRuleCount = output.ruleCount
            self.scriptletFilters = combined.scriptlets
            self.onRuleListsChanged?(lists)
            self.saveManifest(CompiledManifest(fingerprint: fingerprint, identifiers: self.compiledIdentifiers,
                                               ruleCount: output.ruleCount, failures: failures),
                              scriptlets: combined.scriptlets)
            self.matcher = await Task.detached(priority: .utility) { FilterMatcher(filters: combined.network) }.value
            self.onMatcherReady?()
        }
        compileTask = task
        await task.value
    }

    private func saveManifest(_ manifest: CompiledManifest, scriptlets: [ScriptletFilter]) {
        let encoder = JSONEncoder()
        guard let manifestData = try? encoder.encode(manifest),
              let scriptletData = try? encoder.encode(scriptlets) else { return }
        // Write the scriptlets first: a manifest without them must not match.
        try? scriptletData.write(to: scriptletsURL, options: .atomic)
        try? manifestData.write(to: manifestURL, options: .atomic)
    }

    /// Compiles each JSON chunk. If WebKit rejects a chunk (for example an
    /// odd selector), it's split in half until the bad rules are isolated
    /// and dropped, so one bad filter can't disable blocking.
    private func compileIntoWebKit(_ chunks: [String]) async -> ([WKContentRuleList], Int) {
        guard let store = WKContentRuleListStore.default() else { return ([], 0) }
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
        return (lists, failures)
    }

    private static func lookUp(_ store: WKContentRuleListStore, identifier: String) async -> WKContentRuleList? {
        await withCheckedContinuation { continuation in
            store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
                continuation.resume(returning: list)
            }
        }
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
