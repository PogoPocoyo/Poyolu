import Foundation

/// Removes tracking parameters (utm_ and friends) from links, so the
/// pages you open and the links you share don't carry them.
public enum LinkCleaner {
    /// Exact parameter names known to be used only for tracking.
    static let names: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid",
        "igshid", "igsh", "mc_cid", "mc_eid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking",
        "mkt_tok", "srsltid", "si_source", "ref_src", "ref_url", "_ga", "_gl", "s_cid", "spm", "scm",
        "vero_conv", "vero_id", "wickedid", "oly_anon_id", "oly_enc_id", "rb_clickid", "ncid", "sr_share",
        "cvid", "oicd", "epik", "trk", "trkcampaign", "gbraid_source", "gad_source", "gad_campaignid", "gad_adgroupid",
        "irclickid", "zanpid", "li_fat_id", "s_cid_source", "rdt_cid", "mibextid", "wbraid_source", "sc_campaign", "sc_channel", "sc_content", "sc_medium",
        "sc_outcome", "sc_geo", "sc_country", "pk_campaign", "pk_kwd", "pk_source", "pk_medium",
    ]
    /// Name prefixes used only for tracking.
    static let prefixes = ["utm_", "stm_", "pk_", "mtm_", "hmb_", "ga_"]
    /// Parameters that look like trackers but that some sites need to work.
    static let keepOn: [String: Set<String>] = [
        "youtube.com": ["si"],
    ]

    public static func isTracking(_ name: String) -> Bool {
        let lower = name.lowercased()
        return names.contains(lower) || names.contains(name) || prefixes.contains { lower.hasPrefix($0) }
    }

    /// The link without its tracking parameters, or the same link when it
    /// has none (so callers can compare with ===/==).
    public static func clean(_ url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems, !items.isEmpty,
              !items.contains(where: { ["x-amz-signature", "x-goog-signature", "signature", "sig", "oauth_signature"].contains($0.name.lowercased()) }) else { return url }
        let kept = items.filter { !isTracking($0.name) }
        guard kept.count != items.count else { return url }
        components.queryItems = kept.isEmpty ? nil : kept
        // Keep the rest of the query exactly as it was encoded.
        if !kept.isEmpty, let query = url.query(percentEncoded: true) {
            let pieces = query.split(separator: "&", omittingEmptySubsequences: false).filter { piece in
                let name = piece.split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
                return !isTracking(name.removingPercentEncoding ?? name)
            }
            components.percentEncodedQuery = pieces.joined(separator: "&")
        }
        return components.url ?? url
    }
}
