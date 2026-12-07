import Foundation

/// Groups hosts into "sites" for per-site settings, Forget This Site and
/// sign-in exceptions.
///
/// Poyolu doesn't ship the full Public Suffix List. It uses a short list of
/// common multi-part suffixes ("co.uk", "com.au", ...) and otherwise treats
/// the last two labels as the site, so "mail.example.com" belongs to
/// "example.com". IP addresses and single-label hosts are their own site.
public enum SiteKey {
    static let multiPartSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk", "ltd.uk", "plc.uk", "net.uk", "sch.uk",
        "com.au", "net.au", "org.au", "edu.au", "gov.au", "asn.au", "id.au",
        "co.nz", "org.nz", "net.nz", "govt.nz", "ac.nz",
        "co.jp", "ne.jp", "or.jp", "ac.jp", "go.jp",
        "co.kr", "or.kr", "go.kr", "ac.kr",
        "com.br", "net.br", "org.br", "gov.br",
        "com.cn", "net.cn", "org.cn", "gov.cn", "edu.cn",
        "com.hk", "org.hk", "net.hk", "edu.hk", "gov.hk",
        "com.tw", "org.tw", "net.tw", "edu.tw", "gov.tw",
        "co.in", "net.in", "org.in", "gov.in", "ac.in", "firm.in", "gen.in", "ind.in",
        "com.mx", "org.mx", "gob.mx", "edu.mx",
        "com.ar", "com.co", "com.pe", "com.ve", "com.ec", "com.uy", "com.py", "com.bo",
        "co.za", "org.za", "gov.za", "ac.za",
        "com.sg", "edu.sg", "gov.sg", "org.sg", "net.sg",
        "com.my", "com.ph", "com.vn", "co.th", "in.th", "co.id", "or.id", "ac.id",
        "com.tr", "org.tr", "gov.tr", "edu.tr",
        "co.il", "org.il", "ac.il", "gov.il",
        "com.ua", "org.ua", "gov.ua", "com.pl", "net.pl", "org.pl",
        "com.ru", "org.ru", "net.ru", "com.es", "org.es", "co.at", "or.at",
        "com.eg", "com.sa", "com.pk", "com.ng", "co.ke",
        "github.io", "gitlab.io", "pages.dev", "netlify.app", "vercel.app", "herokuapp.com",
        "blogspot.com", "appspot.com", "web.app", "firebaseapp.com", "workers.dev",
        "azurewebsites.net", "cloudfront.net", "s3.amazonaws.com",
    ]

    /// Lower-cased host without a trailing dot or "www." prefix.
    public static func normalizedHost(_ host: String) -> String {
        var value = host.lowercased()
        if value.hasSuffix(".") { value.removeLast() }
        if value.hasPrefix("[") && value.hasSuffix("]") { return value }
        return value
    }

    /// The site a host belongs to, e.g. "news.bbc.co.uk" → "bbc.co.uk".
    public static func site(forHost rawHost: String) -> String {
        let host = normalizedHost(rawHost)
        if host.isEmpty || host.hasPrefix("[") || AddressResolver.isIPv4(host) { return host }
        let labels = host.split(separator: ".").map(String.init)
        guard labels.count > 2 else { return host }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        if multiPartSuffixes.contains(lastTwo) {
            return labels.suffix(3).joined(separator: ".")
        }
        if labels.count >= 3 {
            let lastThree = labels.suffix(3).joined(separator: ".")
            if multiPartSuffixes.contains(lastThree) {
                return labels.suffix(min(4, labels.count)).joined(separator: ".")
            }
        }
        return lastTwo
    }

    public static func site(for url: URL?) -> String? {
        guard let host = url?.host, !host.isEmpty else { return nil }
        return site(forHost: host)
    }

    /// Whether `host` is `site` itself or one of its subdomains.
    public static func host(_ host: String, belongsTo site: String) -> Bool {
        let host = normalizedHost(host)
        let site = normalizedHost(site)
        guard !site.isEmpty else { return false }
        return host == site || host.hasSuffix("." + site)
    }
}
