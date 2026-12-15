import NaturalLanguage
import Observation
import SwiftUI
import Translation
import WebKit

/// One translation at a time, scoped to the current main document of one WebTab.
@MainActor
@Observable
final class PageTranslation {
    struct Request: Identifiable {
        let id = UUID()
        let navigation: UInt64
        let url: URL
        let target: Locale.Language
    }

    var isChoosingLanguage = false
    var selectedLanguage: Locale.Language?
    private(set) var pending: Request?
    private var applied: Request?
    private static let world = WKContentWorld.world(name: "PoyoluPageTranslation")

    func showsOriginalAction(for tab: WebTab) -> Bool {
        guard let applied else { return false }
        return matches(applied, tab)
    }

    func canTranslate(_ tab: WebTab) -> Bool {
        guard let scheme = tab.url?.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return !tab.isLoading && pending == nil
    }

    /// Uses on-device language recognition with an HTML-language fallback.
    /// This check never translates text, fetches language packs, or writes to the page.
    func isForeignLanguage(on tab: WebTab) async -> Bool {
        guard canTranslate(tab) else { return false }
        let script = """
            return {
                lang: document.documentElement.lang || '',
                text: (document.querySelector('main, article, [role=main]') || document.body)
                    ?.innerText.slice(0, 1800) || ''
            };
            """
        guard let sample = try? await tab.webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: Self.world) as? [String: String] else { return false }
        let text = (sample["text"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }

        let recognizer = NLLanguageRecognizer()
        if text.count >= 32 { recognizer.processString(text) }
        let best = recognizer.languageHypotheses(withMaximum: 1).first
        let probable = best.flatMap { $0.value >= 0.45 ? $0.key.rawValue : nil }
        let declared = (sample["lang"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source = probable ?? (declared.isEmpty ? nil : declared),
              let sourceCode = Locale.Language(identifier: source).languageCode?.identifier,
              sourceCode != "und" else { return false }
        return sourceCode != (Locale.current.language.languageCode?.identifier ?? "en")
    }

    func start(_ target: Locale.Language, on tab: WebTab) {
        guard canTranslate(tab), !showsOriginalAction(for: tab), let url = tab.url else { return }
        pending = Request(navigation: tab.readerNavigationRevision, url: url, target: target)
    }

    func cancel(_ request: Request, on tab: WebTab) {
        guard pending?.id == request.id else { return }
        pending = nil
        let view = tab.webView
        Task { _ = try? await Self.run(PageTranslationScripts.restore, request: request, on: view) }
    }

    func navigationStarted(on tab: WebTab) {
        isChoosingLanguage = false
        selectedLanguage = nil
        if let pending { cancel(pending, on: tab) }
    }

    func documentReplaced(on tab: WebTab) {
        navigationStarted(on: tab)
        applied = nil
    }

    func showOriginal(on tab: WebTab) async -> Bool {
        guard let applied, matches(applied, tab) else { return false }
        let response = try? await Self.run(PageTranslationScripts.restore, request: applied, on: tab.webView) as? Bool
        if self.applied?.id == applied.id { self.applied = nil }
        return response == true
    }

    func translate(_ request: Request, on tab: WebTab, with session: TranslationSession,
                   whileSelected selected: () -> Bool) async -> String? {
        func isActive() -> Bool {
            !Task.isCancelled && selected() && pending?.id == request.id && matches(request, tab)
        }
        guard isActive() else { cancel(request, on: tab); return nil }
        do {
            let started = try await Self.run(PageTranslationScripts.collect, request: request, on: tab.webView) as? Bool
            guard isActive() else { cancel(request, on: tab); return nil }
            guard started == true else { throw Failure.noText }
            var totalWritten = 0, totalSkipped = 0
            repeat {
                let payload = try await Self.run(PageTranslationScripts.next, request: request, on: tab.webView) as? [String: Any]
                guard isActive() else { cancel(request, on: tab); return nil }
                guard let payload, let segments = payload["segments"] as? [String],
                      let done = payload["done"] as? Bool else { throw Failure.pageChanged }
                if !segments.isEmpty {
                    var replacements: [String] = []
                    var start = 0
                    // Keep each Apple request bounded even if a single DOM text
                    // node contains a very long article.
                    while start < segments.count {
                        var end = start, units = 0
                        while end < segments.count && end - start < 60 && units + segments[end].utf16.count <= 12000 {
                            units += segments[end].utf16.count
                            end += 1
                        }
                        guard end > start else { throw Failure.unavailable }
                        let requests = segments[start..<end].enumerated().map {
                            TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                        }
                        let responses = try await session.translations(from: requests)
                        guard isActive() else { cancel(request, on: tab); return nil }
                        var ordered: [String?] = Array(repeating: nil, count: requests.count)
                        for response in responses {
                            guard let identifier = response.clientIdentifier, let index = Int(identifier),
                                  ordered.indices.contains(index), ordered[index] == nil,
                                  !response.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                                throw Failure.unavailable
                            }
                            ordered[index] = response.targetText
                        }
                        let batch = ordered.compactMap { $0 }
                        guard batch.count == requests.count else { throw Failure.unavailable }
                        replacements.append(contentsOf: batch)
                        start = end
                    }
                    let result = try await Self.run(PageTranslationScripts.apply, request: request, on: tab.webView,
                                                    extra: ["replacements": replacements]) as? [String: Int]
                    guard isActive() else { cancel(request, on: tab); return nil }
                    guard let written = result?["written"], let skipped = result?["skipped"] else { throw Failure.pageChanged }
                    totalWritten += written
                    totalSkipped += skipped
                }
                if done { break }
            } while isActive()
            guard isActive() else { cancel(request, on: tab); return nil }
            guard totalWritten > 0 else {
                throw totalSkipped > 0 ? Failure.pageChanged : Failure.noText
            }
            applied = request
            pending = nil
            return totalSkipped > 0 ? "Page translated. Some text changed while translating." : "Page translated"
        } catch {
            let active = isActive()
            cancel(request, on: tab)
            guard active, !(error is CancellationError) else { return nil }
            if let failure = error as? Failure { return failure.message }
            return "Translation unavailable. Check the language or try again."
        }
    }

    private func matches(_ request: Request, _ tab: WebTab) -> Bool {
        tab.readerNavigationRevision == request.navigation && tab.url == request.url && tab.webView.url == request.url
    }

    private static func run(_ script: String, request: Request, on view: WKWebView,
                            extra: [String: Any] = [:]) async throws -> Any? {
        var arguments = extra
        arguments["token"] = request.id.uuidString
        return try await view.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: world)
    }

    private enum Failure: Error {
        case noText, unavailable, pageChanged
        var message: String {
            switch self {
            case .noText: return "There’s no translatable text on this page."
            case .unavailable: return "Couldn’t translate this page."
            case .pageChanged: return "The page changed. Try translating it again."
            }
        }
    }
}

/// Owned by the main browser, not the page menu that closes before translation.
/// Changing tabs or hiding the page unmounts the task and discards stale results.
@MainActor
struct PageTranslationHost: ViewModifier {
    @Environment(BrowserModel.self) private var model
    let visible: Bool

    func body(content: Content) -> some View {
        let tab = visible ? model.selectedWebTab : nil
        content
            .sheet(isPresented: Binding(get: { tab?.pageTranslation.isChoosingLanguage == true },
                                        set: { tab?.pageTranslation.isChoosingLanguage = $0 }),
                   onDismiss: {
                       guard let tab, let target = tab.pageTranslation.selectedLanguage else { return }
                       tab.pageTranslation.selectedLanguage = nil
                       guard model.selectedWebTab === tab, visible,
                             !model.isShowingSearch, !model.isShowingTabSwitcher else { return }
                       tab.pageTranslation.start(target, on: tab)
                       if tab.pageTranslation.pending != nil { model.showToast("Translating page…") }
                   }) {
                if let tab {
                    TranslationLanguages { target in tab.pageTranslation.selectedLanguage = target }
                }
            }
            .background {
                if let tab, let request = tab.pageTranslation.pending {
                    Color.clear
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .translationTask(source: nil, target: request.target) { session in
                            let message = await tab.pageTranslation.translate(request, on: tab, with: session) {
                                model.selectedWebTab === tab && !model.isShowingTabSwitcher && !model.isShowingSearch
                            }
                            if let message, model.selectedWebTab === tab { model.showToast(message) }
                        }
                        .onDisappear { tab.pageTranslation.cancel(request, on: tab) }
                        .id(request.id)
                }
            }
    }
}

private struct TranslationLanguages: View {
    @Environment(\.dismiss) private var dismiss
    let translate: (Locale.Language) -> Void
    @State private var languages: [Locale.Language]?

    var body: some View {
        NavigationStack {
            Group {
                if let languages {
                    if languages.isEmpty {
                        ContentUnavailableView("Translation Unavailable", systemImage: "translate")
                    } else {
                        List {
                            Section {
                                ForEach(languages, id: \.self) { language in
                                    Button(name(language)) {
                                        translate(language)
                                        dismiss()
                                    }
                                }
                            } footer: {
                                Text("Apple translates page text on your device. You may be asked to download a language. Forms, embedded pages, and images aren’t translated.")
                            }
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Translate Page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                languages = await LanguageAvailability().supportedLanguages.sorted {
                    name($0).localizedStandardCompare(name($1)) == .orderedAscending
                }
            }
        }
    }

    private func name(_ language: Locale.Language) -> String {
        let identifier = language.minimalIdentifier
        return Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}
