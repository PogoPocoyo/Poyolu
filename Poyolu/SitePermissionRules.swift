import SwiftUI
import WebKit

enum SitePermission: String, CaseIterable, Identifiable {
    case camera, microphone, location
    var id: Self { self }
    var label: String { rawValue.capitalized }

    var canManage: Bool {
        if self != .location { return true }
        if #available(iOS 27.0, *) { return true }
        return false
    }
}

@MainActor @Observable
final class SitePermissionRules {
    static let shared = SitePermissionRules()
    private static let storageKey = "poyolu.sitePermissionBlocks.v1"
    private var normalBlocks = Set(UserDefaults.standard.stringArray(forKey: storageKey) ?? [])
    private var privateBlocks: Set<String> = []

    private init() {}

    static func origin(scheme: String, host: String, port: Int?) -> String? {
        guard scheme.lowercased() == "https", !host.isEmpty else { return nil }
        let host = host.lowercased()
        return "\(host)|\((port ?? 0) == 0 ? 443 : port ?? 443)"
    }

    static func origin(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme, let host = url.host else { return nil }
        return origin(scheme: scheme, host: host, port: url.port)
    }

    func clearPrivate() { privateBlocks.removeAll() }

    private func key(_ permission: SitePermission, _ origin: String, _ tab: WebTab) -> String {
        "\(tab.profileID?.uuidString ?? "default")|\(permission.rawValue)|\(origin)"
    }

    func isBlocked(_ permission: SitePermission, origin: String, in tab: WebTab) -> Bool {
        let key = key(permission, origin, tab)
        return tab.mode == .private ? privateBlocks.contains(key) : normalBlocks.contains(key)
    }

    func setBlocked(_ blocked: Bool, _ permission: SitePermission, origin: String, in tab: WebTab) {
        let key = key(permission, origin, tab)
        if tab.mode == .private {
            if blocked { privateBlocks.insert(key) } else { privateBlocks.remove(key) }
        } else {
            if blocked { normalBlocks.insert(key) } else { normalBlocks.remove(key) }
            UserDefaults.standard.set(Array(normalBlocks).sorted(), forKey: Self.storageKey)
        }
    }
}

extension WebTab {
    func canUsePermission(
        _ permissions: [SitePermission], origin: WKSecurityOrigin, frame: WKFrameInfo
    ) -> Bool {
        let rules = SitePermissionRules.shared
        guard frame.isMainFrame,
              let current = SitePermissionRules.origin(of: webView.url),
              SitePermissionRules.origin(scheme: origin.protocol, host: origin.host, port: origin.port) == current,
              SitePermissionRules.origin(of: frame.request.url) == current else { return false }
        return !permissions.contains { rules.isBlocked($0, origin: current, in: self) }
    }
}

struct SpotSitePermissions: View {
    let tab: WebTab
    let origin: String

    private var rules: SitePermissionRules { .shared }

    var body: some View {
        DisclosureGroup("Site Permissions") {
            ForEach(SitePermission.allCases) { permission in
                if permission.canManage {
                    Picker(permission.label, selection: Binding(
                        get: { rules.isBlocked(permission, origin: origin, in: tab) },
                        set: { value in
                            guard SitePermissionRules.origin(of: tab.webView.url) == origin else { return }
                            rules.setBlocked(value, permission, origin: origin, in: tab)
                            tab.webView.reload()
                        }
                    )) {
                        Text("Ask (WebKit)").tag(false)
                        Text("Block").tag(true)
                    }
                    .pickerStyle(.menu)
                } else {
                    LabeledContent("Location", value: "Managed by iOS")
                }
            }
            Text("Ask removes Poyolu’s block. Existing WebKit or iOS permission decisions may still apply. Changes reload the page.")
                .font(.caption)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .id(origin)
    }
}
