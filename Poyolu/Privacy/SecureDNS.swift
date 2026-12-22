import Foundation
import NetworkExtension
import Observation

/// Encrypted DNS (DNS over HTTPS) through a provider the person picks.
/// iOS applies it to the whole device once it's turned on in Settings >
/// General > VPN & Device Management > DNS.
enum DNSProvider: String, CaseIterable, Identifiable, Sendable {
    case off, cloudflare, google, quad9, adguard, mullvad

    var id: String { rawValue }

    var name: String {
        switch self {
        case .off: "Off"
        case .cloudflare: "Cloudflare (1.1.1.1)"
        case .google: "Google Public DNS"
        case .quad9: "Quad9"
        case .adguard: "AdGuard DNS"
        case .mullvad: "Mullvad DNS"
        }
    }

    var detail: String {
        switch self {
        case .off: "Use your network's DNS"
        case .cloudflare: "Fast, no logs kept past 25 hours"
        case .google: "Fast and widely available"
        case .quad9: "Blocks known malicious sites"
        case .adguard: "Blocks ads and trackers"
        case .mullvad: "No logs, run by a VPN company"
        }
    }

    var servers: [String] {
        switch self {
        case .off: []
        case .cloudflare: ["1.1.1.1", "1.0.0.1", "2606:4700:4700::1111", "2606:4700:4700::1001"]
        case .google: ["8.8.8.8", "8.8.4.4", "2001:4860:4860::8888", "2001:4860:4860::8844"]
        case .quad9: ["9.9.9.9", "149.112.112.112", "2620:fe::fe", "2620:fe::9"]
        case .adguard: ["94.140.14.14", "94.140.15.15", "2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff"]
        case .mullvad: ["194.242.2.2", "2a07:e340::2"]
        }
    }

    var serverURL: URL? {
        switch self {
        case .off: nil
        case .cloudflare: URL(string: "https://cloudflare-dns.com/dns-query")
        case .google: URL(string: "https://dns.google/dns-query")
        case .quad9: URL(string: "https://dns.quad9.net/dns-query")
        case .adguard: URL(string: "https://dns.adguard-dns.com/dns-query")
        case .mullvad: URL(string: "https://dns.mullvad.net/dns-query")
        }
    }
}

@MainActor
@Observable
final class SecureDNS {
    static let providerKey = "poyolu.secureDNS"

    private(set) var provider: DNSProvider =
        DNSProvider(rawValue: UserDefaults.standard.string(forKey: SecureDNS.providerKey) ?? "") ?? .off
    /// True once iOS has it switched on (in Settings).
    private(set) var isEnabledInSettings = false
    private(set) var isWorking = false
    /// Why the last change failed, in plain words.
    private(set) var problem: String?

    func refresh() async {
        let manager = NEDNSSettingsManager.shared()
        do {
            try await manager.loadFromPreferences()
            isEnabledInSettings = manager.dnsSettings != nil && manager.isEnabled
        } catch {
            isEnabledInSettings = false
        }
    }

    func choose(_ choice: DNSProvider) async {
        isWorking = true
        problem = nil
        defer { isWorking = false }
        let manager = NEDNSSettingsManager.shared()
        do {
            try await manager.loadFromPreferences()
            if choice == .off {
                if manager.dnsSettings != nil { try await manager.removeFromPreferences() }
            } else {
                let settings = NEDNSOverHTTPSSettings(servers: choice.servers)
                settings.serverURL = choice.serverURL
                manager.dnsSettings = settings
                manager.localizedDescription = "Poyolu Secure DNS (\(choice.name))"
                try await manager.saveToPreferences()
            }
            provider = choice
            UserDefaults.standard.set(choice.rawValue, forKey: Self.providerKey)
            await refresh()
        } catch {
            problem = Self.explain(error)
        }
    }

    private static func explain(_ error: Error) -> String {
        let text = error.localizedDescription
        if text.localizedCaseInsensitiveContains("permission") || text.localizedCaseInsensitiveContains("entitle") {
            return "iOS didn't let Poyolu add DNS settings. The certificate Poyolu was signed with needs the DNS Settings capability."
        }
        return "Couldn't change DNS settings: \(text)"
    }
}
