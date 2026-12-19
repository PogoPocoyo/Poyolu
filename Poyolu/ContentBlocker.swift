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
        var etag: String?
        var lastModified: String?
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

    @ObservationIgnored private var scriptletIndex = ScriptletIndex([])
    @ObservationIgnored private var scriptletPageExceptions: FilterMatcher?
    @ObservationIgnored private(set) var matcher: FilterMatcher?
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var compileTask: Task<Void, Never>?
    @ObservationIgnored private var compiledIdentifiers: [String] = []
    @ObservationIgnored private var installedFingerprint: String?
    @ObservationIgnored private var matcherTask: Task<Void, Never>?
    @ObservationIgnored private var pendingUpdateIDs: [String]?

    /// Bump when the parser or compiler changes what they produce.
    static let compilerVersion = "4"
    @ObservationIgnored private var compileGeneration = 0

    private struct ScriptletCache: Codable, Sendable {
        var filters: [ScriptletFilter]
        var pageExceptions: [NetworkFilter]
    }

    private struct PageRules: Sendable {
        let index: ScriptletIndex
        let exceptions: FilterMatcher?

        init(_ cache: ScriptletCache) {
            index = ScriptletIndex(cache.filters)
            exceptions = cache.pageExceptions.isEmpty ? nil : FilterMatcher(filters: cache.pageExceptions)
        }
    }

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
    private func scriptletCache(for manifest: CompiledManifest) -> URL {
        folder.appendingPathComponent("\(manifest.identifiers.first ?? "empty")-scriptlets.json")
    }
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
        guard blockingOn else {
            await compile(enabled: ids, blockingOn: false)
            return
        }
        guard !isUpdating else {
            pendingUpdateIDs = ids
            await compile(enabled: ids, blockingOn: true)
            return
        }
        let generation = compileGeneration
        isUpdating = true
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var changed = false
        for id in ids {
            guard let info = FilterListCatalog.info(id) else { continue }
            var status = statuses[id] ?? ListStatus()
            do {
                var request = URLRequest(url: info.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
                request.setValue("text/plain", forHTTPHeaderField: "Accept")
                let destination = listURL(id)
                let hasLocalCopy = FileManager.default.fileExists(atPath: destination.path)
                if hasLocalCopy {
                    request.setValue(status.etag, forHTTPHeaderField: "If-None-Match")
                    request.setValue(status.lastModified, forHTTPHeaderField: "If-Modified-Since")
                }
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.url?.scheme == "https" else {
                    throw URLError(.badServerResponse)
                }
                if http.statusCode == 200 {
                    let written = try await Task.detached(priority: .utility) {
                        guard (101...16_000_000).contains(data.count),
                              let body = String(data: data, encoding: .utf8),
                              !body.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") else {
                            throw URLError(.badServerResponse)
                        }
                        // Publishers without validators may send the same bytes.
                        // Preserve the mtime in that case for the compiled cache.
                        if let old = try? Data(contentsOf: destination, options: .mappedIfSafe), old == data {
                            return false
                        }
                        try data.write(to: destination, options: .atomic)
                        return true
                    }.value
                    changed = changed || written
                    status.etag = http.value(forHTTPHeaderField: "ETag")
                    status.lastModified = http.value(forHTTPHeaderField: "Last-Modified")
                } else if http.statusCode != 304 || !hasLocalCopy ||
                            (status.etag == nil && status.lastModified == nil) {
                    throw URLError(.badServerResponse)
                }
                status.lastUpdated = Date()
                status.lastError = nil
            } catch {
                status.lastError = "Couldn't download: \(error.localizedDescription)"
            }
            statuses[id] = status
        }
        saveStatuses()
        isUpdating = false
        if let pending = pendingUpdateIDs {
            pendingUpdateIDs = nil
            await update(enabled: pending, blockingOn: true)
        } else if generation == compileGeneration,
                  changed || installedFingerprint != fingerprint(enabled: ids) || lastCompileError != nil {
            await compile(enabled: ids, blockingOn: true)
        }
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
              manifest.fingerprint == fingerprint(enabled: ids),
              let store = WKContentRuleListStore.default() else { return false }
        let generation = compileGeneration
        var lists: [WKContentRuleList] = []
        for identifier in manifest.identifiers {
            let lookedUp = await Self.lookUp(store, identifier: identifier)
            if generation != compileGeneration || Task.isCancelled { return true }
            guard let list = lookedUp else { return false }
            lists.append(list)
        }
        guard generation == compileGeneration, !Task.isCancelled else { return true }
        let cacheURL = scriptletCache(for: manifest)
        let rules = await Task.detached(priority: .userInitiated) { () -> PageRules? in
            guard let data = try? Data(contentsOf: cacheURL),
                  let cache = try? JSONDecoder().decode(ScriptletCache.self, from: data) else { return nil }
            return PageRules(cache)
        }.value
        guard generation == compileGeneration, !Task.isCancelled else { return true }
        guard let rules else { return false }
        installedFingerprint = manifest.fingerprint
        compiledIdentifiers = manifest.identifiers
        ruleLists = lists
        scriptletIndex = rules.index
        scriptletPageExceptions = rules.exceptions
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
                var combined = ParsedFilterList()
                var found = false
                for url in sources {
                    guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                    found = true
                    combined.append(FilterParser.parse(text))
                }
                if !found, !sources.isEmpty { combined = FilterParser.parse(FilterListCatalog.starterRules) }
                return FilterMatcher(filters: combined.effectiveNetwork)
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
        compileGeneration += 1
        let generation = compileGeneration
        compileTask?.cancel()
        matcherTask?.cancel()
        matcherTask = nil
        guard blockingOn else {
            pendingUpdateIDs = nil
            installedFingerprint = nil
            ruleLists = []
            scriptletIndex = ScriptletIndex([])
            scriptletPageExceptions = nil
            matcher = nil
            compiledRuleCount = 0
            isCompiling = false
            onRuleListsChanged?([])
            return
        }
        let sources: [(String, URL?)] = ids.map { ($0, listURL($0)) }
        let fingerprint = fingerprint(enabled: ids)
        let task = Task { [weak self] in
            guard let self else { return }
            self.isCompiling = true
            defer { if generation == self.compileGeneration { self.isCompiling = false } }

            let parsed = await Task.detached(priority: .utility) { () -> ([String: ParsedFilterList], ParsedFilterList) in
                var perList: [String: ParsedFilterList] = [:]
                var combined = ParsedFilterList()
                for (id, url) in sources {
                    guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                    let list = FilterParser.parse(text)
                    perList[id] = list
                    combined.append(list)
                }
                if perList.isEmpty, !sources.isEmpty {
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
            let (output, scriptletCache, pageRules, network) = await Task.detached(priority: .utility) {
                let network = combined.effectiveNetwork
                let cache = ScriptletCache(filters: combined.scriptlets, pageExceptions: network.filter(\.isPageAllowlist))
                return (ContentRuleCompiler.compile(combined), cache, PageRules(cache), network)
            }.value
            if Task.isCancelled { return }

            guard let (lists, identifiers, skipped) = await self.compileIntoWebKit(output.batches) else { return }
            if Task.isCancelled { self.removeCompiled(identifiers); return }
            let savedIDs = (try? Data(contentsOf: self.manifestURL))
                .flatMap { try? JSONDecoder().decode(CompiledManifest.self, from: $0) }?.identifiers ?? []
            let previousIdentifiers = Array(Set(self.compiledIdentifiers + savedIDs))
            self.installedFingerprint = fingerprint
            self.compiledIdentifiers = identifiers
            self.ruleLists = lists
            self.compiledRuleCount = max(0, output.ruleCount - skipped)
            self.lastCompileError = skipped == 0 ? nil : "\(skipped) rules could not be safely applied by WebKit."
            self.scriptletIndex = pageRules.index
            self.scriptletPageExceptions = pageRules.exceptions
            self.matcher = nil
            self.onRuleListsChanged?(lists)
            if self.saveManifest(CompiledManifest(fingerprint: fingerprint, identifiers: identifiers,
                                                 ruleCount: self.compiledRuleCount, failures: skipped),
                                 scriptlets: scriptletCache) {
                self.removeCompiled(previousIdentifiers)
            }
            let matcher = await Task.detached(priority: .utility) { FilterMatcher(filters: network) }.value
            if Task.isCancelled { return }
            self.matcher = matcher
            self.onMatcherReady?()
        }
        compileTask = task
        await task.value
    }

    private func saveManifest(_ manifest: CompiledManifest, scriptlets: ScriptletCache) -> Bool {
        let encoder = JSONEncoder()
        guard let manifestData = try? encoder.encode(manifest),
              let scriptletData = try? encoder.encode(scriptlets) else { return false }
        // Write the scriptlets first: a manifest without them must not match.
        do {
            try scriptletData.write(to: scriptletCache(for: manifest), options: .atomic)
            try manifestData.write(to: manifestURL, options: .atomic)
            return true
        } catch { return false }
    }

    /// Retry a rejected batch only with its exception tail attached. The old
    /// generation stays installed until the new one is complete.
    private func compileIntoWebKit(_ batches: [ContentRuleCompiler.Batch]) async -> ([WKContentRuleList], [String], Int)? {
        guard let store = WKContentRuleListStore.default() else { return nil }
        let prefix = "poyolu-" + UUID().uuidString
        var lists: [WKContentRuleList] = []
        var identifiers: [String] = []
        var pending = Array(batches.reversed())
        var attempts = 0
        var skipped = 0
        while let batch = pending.popLast() {
            if Task.isCancelled { removeCompiled(identifiers); return nil }
            // A rejected exception tail can affect every split. Limit work and
            // keep existing lists instead of publishing a badly incomplete set.
            guard attempts < 400 else {
                removeCompiled(identifiers)
                lastCompileError = "WebKit rejected a filter update. Previous rules, if available, were kept."
                return nil
            }
            let id = "\(prefix)-\(attempts)"
            attempts += 1
            do {
                let list = try await Self.compile(store, identifier: id, json: batch.json)
                identifiers.append(id)
                if Task.isCancelled { removeCompiled(identifiers); return nil }
                lists.append(list)
            } catch {
                if Task.isCancelled { removeCompiled(identifiers); return nil }
                if batch.bodyCount > 1 {
                    pending.append(contentsOf: batch.split().reversed())
                } else {
                    skipped += batch.bodyCount
                }
            }
        }
        if lists.isEmpty, !batches.isEmpty {
            lastCompileError = "WebKit rejected the filter lists. Previous rules, if available, were kept."
            return nil
        }
        return (lists, identifiers, skipped)
    }

    private func removeCompiled(_ identifiers: [String]) {
        guard let store = WKContentRuleListStore.default() else { return }
        for id in identifiers { store.removeContentRuleList(forIdentifier: id) { _ in } }
        if let first = identifiers.first {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent("\(first)-scriptlets.json"))
        }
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
        guard let url, let host = url.host, !scriptletIndex.isEmpty,
              scriptletPageExceptions?.allowsPage(url) != true else { return nil }
        return PageScripts.scriptletBundle(scriptletIndex.invocations(for: host), pageURL: url)
    }

    private func saveStatuses() {
        if let data = try? JSONEncoder().encode(statuses) {
            try? data.write(to: statusURL, options: .atomic)
        }
    }
}
