import PoyoluSync
import SwiftUI
import WebKit

/// Mozilla's own sign-in page, in a throwaway web view. The page talks to
/// Poyolu through WebChannel events, the way it talks to Firefox.
struct SignInView: View {
    @Environment(SyncModel.self) private var sync
    let attempt: FxASignInAttempt

    var body: some View {
        NavigationStack {
            SignInWebView(url: attempt.authorizationURL(config: sync.client.config)) { detail in
                sync.handleWebChannelMessage(detail)
            }
            .ignoresSafeArea(edges: .bottom)
            .overlay {
                if sync.isCompletingSignIn {
                    ProgressView("Finishing sign-in…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .navigationTitle("Mozilla Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { sync.signInAttempt = nil }
                }
            }
            .alert("Couldn't Sign In", isPresented: Binding(get: { sync.signInError != nil },
                                                           set: { if !$0 { sync.signInError = nil } })) {
                Button("OK") { sync.signInAttempt = nil }
            } message: {
                Text(sync.signInError ?? "")
            }
        }
    }
}

private struct SignInWebView: UIViewRepresentable {
    let url: URL
    let onMessage: @MainActor (String) -> String?

    static let handlerName = "poyoluWebChannel"

    /// Forwards WebChannel requests from the page to Poyolu.
    static let bridge = """
    (function() {
      window.addEventListener('WebChannelMessageToChrome', function(event) {
        var detail = event.detail;
        if (typeof detail !== 'string') { try { detail = JSON.stringify(detail); } catch (e) { return; } }
        window.webkit.messageHandlers.\(handlerName).postMessage(detail);
      }, true);
    })();
    """

    func makeCoordinator() -> Coordinator { Coordinator(onMessage: onMessage) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        // A plain web view's user agent has no "Safari" token, which
        // Mozilla's firewall (Fastly) took for a bot and answered the
        // password step with "The request was blocked for security reasons".
        configuration.applicationNameForUserAgent = SafariUserAgent.applicationName
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        configuration.userContentController.add(context.coordinator, name: Self.handlerName)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        context.coordinator.webView = webView
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: handlerName)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onMessage: @MainActor (String) -> String?
        weak var webView: WKWebView?

        init(onMessage: @escaping @MainActor (String) -> String?) {
            self.onMessage = onMessage
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            // Only Mozilla's accounts site may talk to the account bridge.
            guard message.frameInfo.isMainFrame,
                  message.frameInfo.securityOrigin.host == "accounts.firefox.com",
                  let detail = message.body as? String,
                  let reply = onMessage(detail) else { return }
            // The reply is JSON Poyolu generated, so it's a valid JS object literal.
            webView?.evaluateJavaScript(
                "window.dispatchEvent(new CustomEvent('WebChannelMessageToContent', { detail: \(reply) }));")
        }
    }
}

/// The end of Mobile Safari's user agent, for this iOS version. Web views
/// say only "Mobile/15E148", which sites and firewalls read as an in-app
/// browser or a bot.
enum SafariUserAgent {
    static let applicationName: String = {
        let major = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let minor = ProcessInfo.processInfo.operatingSystemVersion.minorVersion
        return "Version/\(major).\(minor) Mobile/15E148 Safari/604.1"
    }()
}
