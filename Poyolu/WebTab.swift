import Combine
import PoyoluCore
import UIKit
import WebKit

/// A live web view for one tab (or for a Quick Peek sheet) plus the page
/// state the UI shows. Web views stay alive while their tab is open, so
/// switching tabs never reloads a page.
@MainActor
final class WebTab: NSObject, ObservableObject, Identifiable {
    /// Identity of this web view instance (used to present Quick Peek sheets).
    let id = UUID()
    /// The tab this web view belongs to. Nil while it is shown in Quick Peek.
    var tabID: UUID?
    let mode: BrowsingMode
    let webView: WKWebView

    @Published private(set) var title = ""
    @Published private(set) var url: URL?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var progress: Double = 0

    /// Called when the page's URL or title changes.
    var onPageChange: ((WebTab) -> Void)?
    /// Called when the user long-presses a link.
    var onPeekLink: ((URL, WebTab) -> Void)?
    /// Called when a page wants to open a non-web address (mail, phone, apps).
    var onExternalURL: ((URL) -> Void)?

    private var observations: [NSKeyValueObservation] = []

    init(mode: BrowsingMode) {
        self.mode = mode
        let configuration = WKWebViewConfiguration()
        // Normal tabs share the persistent WebKit store. Every Private web view
        // gets its own in-memory store, isolated from normal tabs and from
        // other Private tabs, and discarded when it closes.
        configuration.websiteDataStore = mode == .private ? .nonPersistent() : .default()
        configuration.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observeWebView()
    }

    private func observeWebView() {
        // WebKit posts these KVO changes on the main thread.
        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncFromWebView(pageChanged: true) }
            },
            webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncFromWebView(pageChanged: true) }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncFromWebView(pageChanged: false) }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncFromWebView(pageChanged: false) }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncFromWebView(pageChanged: false) }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.syncFromWebView(pageChanged: false) }
            },
        ]
    }

    private func syncFromWebView(pageChanged: Bool) {
        title = webView.title ?? ""
        if let current = webView.url { url = current }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
        if pageChanged { onPageChange?(self) }
    }

    func load(_ url: URL) {
        self.url = url
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reloadOrStop() {
        if webView.isLoading {
            webView.stopLoading()
        } else if webView.url != nil {
            webView.reload()
        } else if let url {
            load(url)
        }
    }

    /// Releases the page. Called when its tab closes.
    func tearDown() {
        observations.removeAll()
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
    }

    static let inPageSchemes: Set<String> = ["http", "https", "about", "blob", "data"]
}

extension WebTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            return .allow
        }
        if Self.inPageSchemes.contains(scheme) { return .allow }
        // Other schemes (mailto:, tel:, app links) leave Poyolu. Only the main
        // frame may ask, and the user is always asked first.
        if navigationAction.targetFrame?.isMainFrame ?? true, scheme != "javascript" {
            onExternalURL?(url)
        }
        return .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

extension WebTab: WKUIDelegate {
    /// Long-pressing a link opens Quick Peek instead of a context menu.
    func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo) async -> UIContextMenuConfiguration? {
        if let link = elementInfo.linkURL,
           let scheme = link.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            onPeekLink?(link, self)
        }
        return nil
    }

    /// Links that target a new window (target="_blank", window.open) load in
    /// the same tab. Popup handling gets its own controls in a later phase.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}
