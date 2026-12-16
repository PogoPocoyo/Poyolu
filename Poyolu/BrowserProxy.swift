import Foundation
import Network
import SwiftUI
import WebKit

/// A user-supplied HTTP/1.1 CONNECT endpoint, with TLS to the proxy itself.
struct BrowserProxyEndpoint: Equatable {
    let host: String
    let port: UInt16

    init?(_ text: String) {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.range(of: #"^https://[A-Za-z0-9.-]+(?::[0-9]{1,5})?$"#, options: [.regularExpression, .caseInsensitive]) != nil,
              let url = URLComponents(string: input),
              url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.path.isEmpty, url.query == nil, url.fragment == nil,
              let host = url.host?.lowercased(), !host.isEmpty, host.utf8.count <= 253,
              host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                  !label.isEmpty && label.utf8.count <= 63 &&
                      label.first != "-" && label.last != "-" &&
                      label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }),
              let port = UInt16(exactly: url.port ?? 443), port > 0 else { return nil }
        self.host = host
        self.port = port
    }

    var text: String { "https://\(host):\(port)" }
}

@MainActor
enum BrowserProxy {
    nonisolated static let setting = "poyolu.browserTLSProxy"
    // Fixed for the process so changing the setting cannot turn an existing web view
    // into a direct connection. Capture this before the first settings write.
    static let active = UserDefaults.standard.string(forKey: setting).flatMap(BrowserProxyEndpoint.init)

    static func save(_ endpoint: BrowserProxyEndpoint?) {
        _ = active
        if let endpoint {
            UserDefaults.standard.set(endpoint.text, forKey: setting)
        } else {
            UserDefaults.standard.removeObject(forKey: setting)
        }
    }

    private static let configuredStores = NSHashTable<WKWebsiteDataStore>.weakObjects()

    static func configure(_ store: WKWebsiteDataStore) {
        guard let active, let port = NWEndpoint.Port(rawValue: active.port),
              !configuredStores.contains(store) else { return }
        var proxy = ProxyConfiguration(
            httpCONNECTProxy: .hostPort(host: .init(active.host), port: port),
            tlsOptions: NWProtocolTLS.Options()
        )
        proxy.allowFailover = false
        store.proxyConfigurations = [proxy]
        configuredStores.add(store)
    }
}

struct BrowserProxySettingsControls: View {
    @AppStorage(BrowserProxy.setting) private var savedEndpoint = ""
    @State private var draft = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Browser proxy").font(.headline)
            Text(BrowserProxy.active == nil ? "Current session: Off" : "Current session: On")
            TextField("https://proxy.example.com:443", text: $draft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .keyboardType(.URL)
                .accessibilityLabel("HTTPS CONNECT proxy URL")
            HStack(spacing: 20) {
                Button("Save Proxy") {
                    guard let endpoint = BrowserProxyEndpoint(draft) else {
                        error = "Enter an HTTPS proxy with a hostname and optional port. Credentials and paths aren’t supported."
                        return
                    }
                    BrowserProxy.save(endpoint)
                    draft = endpoint.text
                    error = nil
                }
                Button("Turn Off") {
                    BrowserProxy.save(nil)
                    draft = ""
                    error = nil
                }
                .disabled(savedEndpoint.isEmpty)
            }
            .buttonStyle(.borderless)
            if let error {
                Text(error).foregroundStyle(.red)
            }
            if BrowserProxy.active?.text != (savedEndpoint.isEmpty ? nil : savedEndpoint) {
                Text("Fully quit and reopen Poyolu to apply the change.")
            }
            Text("Use a proxy you trust. Covers WebKit’s proxied TCP connections, not other apps, all UDP traffic, or Poyolu’s background services. WebKit is configured not to fall back to a direct connection. Download Video is unavailable while enabled.")
        }
        .font(.footnote)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .onAppear { draft = savedEndpoint }
    }
}
