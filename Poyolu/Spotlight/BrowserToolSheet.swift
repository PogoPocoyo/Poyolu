import Foundation
import PoyoluCore
import SwiftUI
import WebKit

enum BrowserTool: String, Identifiable {
    case paste = "Smart paste"
    case sessions = "Session snapshots"
    case disposable = "Disposable window"
    var id: String { rawValue }
}

struct BrowserToolSheet: View {
    @Environment(BrowserModel.self) private var model
    let tool: BrowserTool

    var body: some View {
        NavigationStack {
            Group {
                switch tool {
                case .paste: PasteInspector()
                case .sessions: SessionList()
                case .disposable: DisposableWindow(model: model)
                }
            }
            .navigationTitle(tool.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tool == .disposable ? "Erase" : "Done") { model.browserTool = nil }
                }
            }
        }
        .presentationDetents(tool == .paste ? [.medium, .large] : [.large])
    }
}

private struct SessionList: View {
    @Environment(BrowserModel.self) private var model
    @State private var sessions: [NamedSession] = []
    @State private var name = ""
    @State private var error: String?
    @State private var loaded = false
    @State private var pending: NamedSession?

    var body: some View {
        List {
            Section {
                TextField("Snapshot name", text: $name)
                Button("Save \(model.activeNormalTabs.count) tabs") {
                    guard let session = NamedSession(name: name, store: model.tabs,
                        profile: model.profiles.preferredID, assignments: model.spaces.assignment) else { return }
                    if save([session] + sessions) { name = "" }
                }
                .disabled(!loaded || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          model.activeNormalTabs.isEmpty)
            } footer: {
                Text("Saves normal tabs and Spaces for this profile on this device. Includes URLs and titles, excluding cookies and form entries. Snapshots remain until deleted here.")
            }
            if let error { Text(error).foregroundStyle(.red) }
            Section("Saved sessions") {
                ForEach(sessions) { session in
                    DisclosureGroup {
                        Button("Restore as additional tabs") {
                            model.restoreSession(session)
                            model.browserTool = nil
                        }
                        ForEach(session.snapshot.tabs, id: \.id) { tab in
                            Text(tab.url?.host ?? "Start page").lineLimit(1)
                        }
                        Button("Delete snapshot", role: .destructive) { pending = session }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(session.name)
                            Text("\(session.snapshot.tabs.count) tabs · \(session.date.formatted())")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if loaded && sessions.isEmpty { Text("No snapshots yet").foregroundStyle(.secondary) }
            }
        }
        .onAppear {
            do {
                sessions = try model.savedSessions()
                loaded = true
            } catch { self.error = "Couldn’t read saved sessions. No data was changed." }
        }
        .confirmationDialog("Delete this snapshot?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }), presenting: pending) { item in
            Button("Delete \(item.name)", role: .destructive) {
                _ = save(sessions.filter { $0.id != item.id })
            }
        }
    }

    private func save(_ updated: [NamedSession]) -> Bool {
        do {
            try model.saveSessions(updated)
            sessions = updated
            error = nil
            return true
        } catch {
            self.error = "Couldn’t save session changes."
            return false
        }
    }
}

private struct PasteInspector: View {
    @Environment(BrowserModel.self) private var model
    @State private var input = ""
    @State private var expanded: [URL] = []
    @State private var lookup: URL?
    @State private var failure = false

    var body: some View {
        Form {
            Section {
                TextField("Link, tracking number or text", text: $input, axis: .vertical)
                    .lineLimit(1...4).autocorrectionDisabled().textInputAutocapitalization(.never)
                PasteButton(payloadType: String.self) { items in input = items.first ?? "" }
                if let current = model.selectedTab?.url {
                    Button("Inspect current address") { input = current.absoluteString }
                }
            } footer: {
                Text("Paste to inspect locally. Nothing is sent until you choose an action.")
            }
            if let intent = PasteIntent.classify(input) {
                switch intent {
                case .tracking(let text):
                    Section("Possible tracking number") {
                        Button("Search for parcel updates") { search("track parcel " + text) }
                        Button("Search as plain text") { search(text) }
                    }
                case .search(let text):
                    Button("Search with \(model.settings.searchEngine.displayName)") { search(text) }
                case .link(let url):
                    preview(url)
                }
            }
        }
        .onChange(of: input) { _, _ in
            expanded = []
            lookup = nil
            failure = false
        }
        .task(id: lookup) {
            guard let url = lookup else { return }
            let next = await ShortLinkRequest.destination(url)
            guard !Task.isCancelled, lookup == url else { return }
            lookup = nil
            if let next, next != url, !expanded.contains(next) {
                expanded.append(contentsOf: LinkPreview.chain(next))
            } else { failure = true }
        }
    }

    @ViewBuilder private func preview(_ initial: URL) -> some View {
        let chain = LinkPreview.chain(initial) + expanded
        if let last = chain.last {
            Section(chain.count == 1 ? "Link" : "Redirect preview") {
                ForEach(Array(chain.enumerated()), id: \.offset) { index, url in
                    VStack(alignment: .leading) {
                        Text("\(index + 1). \(url.host ?? "")").bold()
                        Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                if LinkPreview.shortener(last) && chain.count < 6 {
                    Button("Check \(last.host ?? "short link") online") { failure = false; lookup = last }
                        .disabled(lookup != nil)
                    if lookup != nil { ProgressView() }
                    if failure { Text("Couldn’t resolve this link. The destination may require a browser.") }
                }
            }
            Section {
                Button("Open \(last.host ?? "link")") { open(last) }
                Button("Copy destination") {
                    UIPasteboard.general.string = model.shareable(last).absoluteString
                    model.browserTool = nil
                }
                if chain.count > 1 { Button("Open original instead") { open(initial) } }
            } footer: {
                Text("Only recognised wrappers are decoded. An online check contacts the named shortener once without cookies. Sites may redirect again when opened.")
            }
        }
    }

    private func search(_ query: String) {
        open(model.settings.searchEngine.searchURL(for: query, customTemplate: model.settings.customSearchTemplate))
    }

    private func open(_ url: URL) {
        model.browserTool = nil
        model.load(url)
    }
}

private final class ShortLinkRequest: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func destination(_ url: URL) async -> URL? {
        guard LinkPreview.shortener(url) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 8
        let session = URLSession(configuration: config, delegate: ShortLinkRequest(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode),
              let raw = http.value(forHTTPHeaderField: "Location"),
              let target = URL(string: raw, relativeTo: url)?.absoluteURL,
              LinkPreview.valid(target) else { return nil }
        return target
    }
}

/// This view never enters BrowserModel's tab list, history, previews or sign-in stores.
private struct DisposableWindow: View {
    let model: BrowserModel
    @StateObject private var page = TemporaryPage()
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { page.web.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!page.back).accessibilityLabel("Back")
                TextField("Search or enter website", text: $text)
                    .keyboardType(.webSearch).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().focused($focused).submitLabel(.go)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        guard let target = AddressResolver.resolve(text, engine: model.settings.searchEngine,
                            customTemplate: model.settings.customSearchTemplate)?.url,
                              LinkPreview.valid(target) else { return }
                        page.web.load(URLRequest(url: model.shareable(target)))
                    }
                Button { page.web.reload() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Reload")
            }
            .padding(.horizontal)
            if let message = page.message {
                Text(message).font(.caption).padding(.horizontal)
            }
            if page.address.isEmpty {
                Text("Separate cookies and no saved history. Closing this window or leaving Poyolu erases its session.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            TemporaryWebView(web: page.web)
        }
        .onAppear { page.configure(model); focused = true }

        .onChange(of: page.address) { _, value in if !focused { text = value } }
        .onDisappear { page.erase() }
    }
}

private struct TemporaryWebView: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@MainActor
private final class TemporaryPage: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var address = ""
    @Published var back = false
    @Published var message: String?
    private var secureOnly = false
    private var lastUpgrade: URL?
    private var location: NSKeyValueObservation?
    let web: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsPictureInPictureMediaPlayback = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.allowsBackForwardNavigationGestures = true
        view.allowsLinkPreview = false
        return view
    }()

    func configure(_ model: BrowserModel) {
        secureOnly = model.httpsOnly
        web.navigationDelegate = self
        let controller = web.configuration.userContentController
        if model.settings.contentBlocking {
            for rule in model.blocker.ruleLists { controller.add(rule) }
        }
        location = web.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.address = self.web.url?.absoluteString ?? ""
                self.back = self.web.canGoBack
            }
        }
    }

    func erase() {
        location?.invalidate()
        web.stopLoading()
        web.navigationDelegate = nil
        web.configuration.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast, completionHandler: {})
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, LinkPreview.valid(url), !action.shouldPerformDownload
        else { decisionHandler(.cancel); return }
        if secureOnly && url.scheme?.lowercased() == "http" {
            decisionHandler(.cancel)
            if action.targetFrame?.isMainFrame != false, action.request.httpMethod == "GET",
               var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                parts.scheme = "https"
                if parts.port == 80 { parts.port = nil }
                if let secure = parts.url, secure != lastUpgrade {
                    lastUpgrade = secure
                    webView.load(URLRequest(url: secure))
                } else {
                    message = "This site redirected back to HTTP. HTTPS-only is enabled."
                }
            }
            return
        }
        if action.targetFrame == nil {
            decisionHandler(.cancel)
            if action.navigationType == .linkActivated { webView.load(action.request) }
            return
        }
        message = nil
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        lastUpgrade = nil
        back = webView.canGoBack
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { message = error.localizedDescription }
    }
}
