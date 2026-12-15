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
            let payload = try await Self.run(PageTranslationScripts.collect, request: request, on: tab.webView) as? [String: Any]
            guard isActive() else { cancel(request, on: tab); return nil }
            guard let payload else { throw Failure.unavailable }
            if payload["tooLarge"] as? Bool == true { throw Failure.tooLarge }
            guard let segments = payload["segments"] as? [String], !segments.isEmpty else { throw Failure.noText }
            // Apple determines the source language using the whole batch and
            // manages on-device language downloads. The original stays in WebKit
            // until a replacement is successfully applied.
            let requests = segments.enumerated().map {
                TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
            }
            let responses = try await session.translations(from: requests)
            guard isActive() else { cancel(request, on: tab); return nil }
            var translated: [String?] = Array(repeating: nil, count: segments.count)
            for response in responses {
                guard let key = response.clientIdentifier, let i = Int(key), translated.indices.contains(i),
                      translated[i] == nil, !response.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw Failure.unavailable
                }
                translated[i] = response.targetText
            }
            let replacements = translated.compactMap { $0 }
            guard replacements.count == segments.count else { throw Failure.unavailable }
            let count = try await Self.run(PageTranslationScripts.apply, request: request,
                                           on: tab.webView, extra: ["replacements": replacements]) as? Int ?? 0
            guard isActive() else { cancel(request, on: tab); return nil }
            guard count > 0 else { throw Failure.pageChanged }
            applied = request
            pending = nil
            return count < segments.count ? "Page translated. Some text changed while translating." : "Page translated"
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
        case noText, tooLarge, unavailable, pageChanged
        var message: String {
            switch self {
            case .noText: return "There’s no translatable text on this page."
            case .tooLarge: return "This page is too large to translate in place. Try Reader instead."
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
