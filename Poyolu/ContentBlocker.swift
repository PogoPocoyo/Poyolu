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
        var patched: Bool?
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
    @ObservationIgnored private var files: [String: UUID] = [:]
    @ObservationIgnored private var popupMatcher: FilterMatcher?
    @ObservationIgnored private var hidingExceptions: FilterMatcher?
    private(set) var subscriptions: [FilterSubscription] = []
    var catalog: [FilterListInfo] { FilterListCatalog.all + subscriptions.map(\.info) }

    func addSubscription(_ input: String) -> String? {
        guard let subscription = FilterSubscription(input), subscriptions.count < 12,
              !catalog.contains(where: { $0.url == subscription.url }) else { return nil }
        subscriptions.append(subscription)
        saveSubscriptions()
        return subscription.id
    }

    func removeSubscription(_ id: String) {
        guard subscriptions.contains(where: { $0.id == id }) else { return }
        subscriptions.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: listURL(id))
        statuses[id] = nil
        saveSubscriptions()
        saveStatuses()
    }

    private var subscriptionsURL: URL { folder.appendingPathComponent("subscriptions.json") }
    private func saveSubscriptions() {
        try? JSONEncoder().encode(subscriptions).write(to: subscriptionsURL, options: .atomic)
    }

    /// Bump when the parser or compiler changes what they produce.
    static let compilerVersion = "7"
    @ObservationIgnored var plan = ShieldRules(BrowserSettings())
    @ObservationIgnored var collectEstimates = true {
        didSet {
            if !collectEstimates {
                matcherTask?.cancel()
                matcherTask = nil
                matcher = nil
            }
        }
    }
    @ObservationIgnored private var compileGeneration = 0

    private struct ScriptletCache: Codable, Sendable {
        var filters: [ScriptletFilter]
        var pageExceptions: [NetworkFilter]
        var popupRules: [NetworkFilter]
        var hiding: [NetworkFilter]
    }

    private struct PageRules: Sendable {
        let index: ScriptletIndex
        let exceptions: FilterMatcher?
        let popup: FilterMatcher?
        let hiding: FilterMatcher?

        init(_ cache: ScriptletCache) {
            index = ScriptletIndex(cache.filters)
            popup = FilterMatcher(filters: cache.popupRules)
            hiding = cache.hiding.isEmpty ? nil : FilterMatcher(filters: cache.hiding)
            exceptions = cache.pageExceptions.isEmpty ? nil : FilterMatcher(filters: cache.pageExceptions)
        }
    }

    private struct CompiledManifest: Codable {
        var fingerprint: String
        var identifiers: [String]
        var ruleCount: Int
        var failures: Int
        var files: [String: UUID]?
    }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: subscriptionsURL),
           let saved = try? JSONDecoder().decode([FilterSubscription].self, from: data) {
            subscriptions = Array(saved.filter { FilterSubscription($0.url.absoluteString) != nil }.prefix(12))
        }
        if let data = try? Data(contentsOf: manifestURL),
           let saved = try? JSONDecoder().decode(CompiledManifest.self, from: data) {
            files = saved.files ?? [:]
        }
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
    private func listURL(_ id: String, changes: [String: UUID] = [:]) -> URL {
        if let key = changes[id] ?? files[id] { return candidate(key) }
        // Old settings and imported backups may contain unrecognized IDs.
        guard FilterListCatalog.info(id) != nil else { return folder.appendingPathComponent("missing") }
        return folder.appendingPathComponent("\(id).txt")
    }

    private func candidate(_ key: UUID) -> URL {
        folder.appendingPathComponent("list-\(key.uuidString).txt")
    }

    func lastUpdated(enabled ids: [String]) -> Date? {
        ids.compactMap { statuses[$0]?.lastUpdated }.min()
    }

    func needsUpdate(enabled ids: [String]) -> Bool {
        ids.contains { due($0) }
    }

    private func due(_ id: String) -> Bool {
        guard let date = statuses[id]?.lastUpdated,
              FileManager.default.fileExists(atPath: listURL(id).path) else { return true }
        return Date().timeIntervalSince(date) > (id == "ubo-quick" ? 24 : 96) * 3600
    }

    /// Stage each change separately. The manifest is the single commit point
    /// for both source files and compiled WebKit identifiers.
    func update(enabled ids: [String], blockingOn: Bool, force: Bool = true) async {
        guard blockingOn else {
            await compile(enabled: ids, blockingOn: false)
            return
        }
        guard !isUpdating else {
            pendingUpdateIDs = ids
            compileGeneration += 1
            compileTask?.cancel()
            isCompiling = false
            return
        }
        let generation = compileGeneration
        isUpdating = true
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 60
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var changes: [String: UUID] = [:]
        var updates: [String: FilterDownload.Result] = [:]
        // Limit concurrent downloads so a slow publisher doesn't hold up
        // every subscription. The page loader keeps priority over refreshes.
        let queue = ids.filter { force || due($0) }
        for start in stride(from: 0, to: queue.count, by: 3) {
            guard generation == compileGeneration, !Task.isCancelled else { break }
            var pending: [(String, UUID, Task<FilterDownload.Result, Error>)] = []
            for id in queue[start..<min(start + 3, queue.count)] {
                guard let info = catalog.first(where: { $0.id == id }) else { continue }
                let key = UUID()
                let target = candidate(key)
                let request = FilterDownload(url: info.url, current: listURL(id), etag: statuses[id]?.etag,
                                             modified: statuses[id]?.lastModified, custom: id.hasPrefix("custom-"))
                let task = Task.detached(priority: .utility) {
                    try await request.fetch(session: session, destination: target)
                }
                pending.append((id, key, task))
            }
            for (id, key, task) in pending {
                do {
                    let result = try await task.value
                    if result.changed { changes[id] = key }
                    updates[id] = result
                } catch {
                    if generation == compileGeneration {
                        statuses[id, default: ListStatus()].lastError = "Couldn't download: \(error.localizedDescription)"
                    }
                }
            }
        }
        if generation == compileGeneration, !Task.isCancelled {
            if !changes.isEmpty || installedFingerprint != fingerprint(enabled: ids) || lastCompileError != nil {
                await compile(enabled: ids, blockingOn: true, changes: changes)
            }
            for (id, update) in updates where catalog.contains(where: { $0.id == id }) {
                if let key = changes[id], files[id] != key { continue }
                var status = statuses[id] ?? ListStatus()
                status.lastUpdated = Date()
                status.etag = update.etag
                status.lastModified = update.modified
                status.patched = update.patched
                status.lastError = nil
                statuses[id] = status
            }
            saveStatuses()
        }
        for (id, key) in changes where files[id] != key {
            try? FileManager.default.removeItem(at: candidate(key))
        }
        isUpdating = false
        if let pending = pendingUpdateIDs {
            pendingUpdateIDs = nil
            await update(enabled: pending, blockingOn: true, force: false)
        }
    }

    // MARK: - Compiling

    /// What the compiled lists were built from: the compiler, the enabled
    /// lists and each downloaded file's size and date.
    private func fingerprint(enabled ids: [String], changes: [String: UUID] = [:]) -> String {
        var parts = ["v\(Self.compilerVersion)", plan.fingerprint]
        for id in ids {
            let attributes = try? FileManager.default.attributesOfItem(atPath: listURL(id, changes: changes).path)
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? -1
            let date = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            parts.append("\((changes[id] ?? files[id])?.uuidString ?? id):\(size):\(Int(date))")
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
        popupMatcher = rules.popup
        hidingExceptions = rules.hiding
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
        guard collectEstimates, matcher == nil, matcherTask == nil, !isCompiling else { return }
        let plan = self.plan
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
                plan.apply(to: &combined, ids: ids)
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
    func compile(enabled ids: [String], blockingOn: Bool, changes: [String: UUID] = [:]) async {
        compileGeneration += 1
        let generation = compileGeneration
        compileTask?.cancel()
        matcherTask?.cancel()
        matcherTask = nil
        guard blockingOn else {
            pendingUpdateIDs = nil
            installedFingerprint = nil
            ruleLists = []
            popupMatcher = nil
            hidingExceptions = nil
            scriptletIndex = ScriptletIndex([])
            scriptletPageExceptions = nil
            matcher = nil
            compiledRuleCount = 0
            isCompiling = false
            onRuleListsChanged?([])
            return
        }
        let plan = self.plan
        let sources: [(String, URL?)] = ids.map { ($0, listURL($0, changes: changes)) }
        let fingerprint = fingerprint(enabled: ids, changes: changes)
        let task = Task { [weak self] in
            guard let self else { return }
            self.isCompiling = true
            defer {
                if generation == self.compileGeneration {
                    self.isCompiling = false
                    if self.matcher == nil { self.prepareMatcher(enabled: ids) }
                }
            }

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
                plan.apply(to: &combined, ids: ids)
                return (perList, combined)
            }.value
            if Task.isCancelled { return }

            for id in changes.keys {
                guard let list = parsed.0[id], !list.network.isEmpty || !list.cosmetic.isEmpty ||
                    !list.scriptlets.isEmpty else {
                    self.lastCompileError = "Empty or unsupported list. Previous filters kept."
                    self.statuses[id, default: ListStatus()].lastError = "No supported rules. Previous version kept."
                    return
                }
            }
            var nextStatuses = self.statuses
            for (id, list) in parsed.0 {
                var status = self.statuses[id] ?? ListStatus()
                status.networkRules = list.network.count
                status.cosmeticRules = list.cosmetic.count
                status.scriptlets = list.scriptlets.count
                status.unsupported = list.unsupported
                nextStatuses[id] = status
            }

            let combined = parsed.1
            let (output, scriptletCache, pageRules, network) = await Task.detached(priority: .utility) {
                let network = combined.effectiveNetwork
                let exceptions = network.filter(\.isPageAllowlist)
                let hiding = network.filter { $0.pageException == .elementHiding || $0.pageException == .specificHiding }
                    .map { filter -> NetworkFilter in
                        var rule = filter
                        rule.pageException = .document
                        return rule
                    }
                let cache = ScriptletCache(filters: combined.scriptlets, pageExceptions: exceptions,
                    popupRules: network.filter { $0.resourceTypes.contains(.popup) || $0.isException },
                    hiding: hiding)
                let cacheData = try? JSONEncoder().encode(cache)
                let output = ContentRuleCompiler.compileResolved(network: network, cosmetic: combined.cosmetic)
                return (output, cacheData, PageRules(cache), network)
            }.value
            if Task.isCancelled { return }

            guard let (lists, identifiers, skipped) = await self.compileIntoWebKit(output.batches) else { return }
            if Task.isCancelled { self.removeCompiled(identifiers); return }
            let savedIDs = (try? Data(contentsOf: self.manifestURL))
                .flatMap { try? JSONDecoder().decode(CompiledManifest.self, from: $0) }?.identifiers ?? []
            let previousIdentifiers = self.compiledIdentifiers.isEmpty ? savedIDs : self.compiledIdentifiers
            let nextFiles = self.files.merging(changes) { _, new in new }
            let manifest = CompiledManifest(fingerprint: fingerprint, identifiers: identifiers,
                ruleCount: max(0, output.ruleCount - skipped), failures: skipped, files: nextFiles)
            guard self.saveManifest(manifest, scriptlets: scriptletCache) else {
                self.removeCompiled(identifiers)
                self.lastCompileError = "Couldn't save filters. Previous filters kept."
                return
            }
            for id in changes.keys { try? FileManager.default.removeItem(at: self.listURL(id)) }
            self.files = nextFiles
            self.statuses = nextStatuses
            self.saveStatuses()
            self.popupMatcher = pageRules.popup
            self.hidingExceptions = pageRules.hiding
            self.installedFingerprint = fingerprint
            self.compiledIdentifiers = identifiers
            self.ruleLists = lists
            self.compiledRuleCount = max(0, output.ruleCount - skipped)
            self.lastCompileError = skipped == 0 ? nil : "\(skipped) rules could not be safely applied by WebKit."
            self.scriptletIndex = pageRules.index
            self.scriptletPageExceptions = pageRules.exceptions
            self.matcher = nil
            self.onRuleListsChanged?(lists)
            self.removeCompiled(previousIdentifiers)
            guard self.collectEstimates else { return }
            let matcher = await Task.detached(priority: .utility) { FilterMatcher(filters: network) }.value
            if Task.isCancelled || !self.collectEstimates { return }
            self.matcher = matcher
            self.onMatcherReady?()
        }
        compileTask = task
        await task.value
    }

    private func saveManifest(_ manifest: CompiledManifest, scriptlets: Data?) -> Bool {
        guard let manifestData = try? JSONEncoder().encode(manifest),
              let scriptletData = scriptlets else { return false }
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
        guard let store = WKContentRuleListStore.default() else {
            lastCompileError = "WebKit storage unavailable. Previous filters kept."
            return nil
        }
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
                let json = await Task.detached(priority: .utility) { batch.json }.value
                if Task.isCancelled { removeCompiled(identifiers); return nil }
                let list = try await Self.compile(store, identifier: id, json: json)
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

    func blocksPopup(_ destination: URL, from page: URL) -> Bool {
        popupMatcher?.shouldBlock(destination, pageURL: page, type: .popup) == true
    }

    func scriptletSource(for url: URL?) -> String? {
        guard let url, let host = url.host, !scriptletIndex.isEmpty,
              scriptletPageExceptions?.allowsPage(url) != true else { return nil }
        var actions = scriptletIndex.invocations(for: host)
        if hidingExceptions?.allowsPage(url) == true { actions.removeAll { $0.name == "poyolu-text" } }
        return PageScripts.scriptletBundle(actions, pageURL: url)
    }

    private func saveStatuses() {
        if let data = try? JSONEncoder().encode(statuses) {
            try? data.write(to: statusURL, options: .atomic)
        }
    }
}
