import Foundation

/// Uses only supported public APIs. It intentionally does not replay
/// intercepted WebKit navigations, replace the site's links, or proxy requests.
enum PrivacySignals {
    static func addGPC(to request: URLRequest, enabled: Bool) -> URLRequest {
        guard enabled, request.url?.scheme?.lowercased() == "https" else { return request }
        var result = request
        result.setValue("1", forHTTPHeaderField: "Sec-GPC")
        return result
    }

    static let globalPrivacyControl = #"""
    (() => {
        if (!("globalPrivacyControl" in navigator)) {
            Object.defineProperty(Navigator.prototype, "globalPrivacyControl", {
                get: () => true, configurable: true, enumerable: true
            });
        }
    })();
    """#

    // Only user-activated cross-origin links. Leave forms, same-origin
    // navigation, and WebKit history alone. An existing stricter policy wins.
    static let trimLinkReferrer = #"""
    (() => {
        const strict = new Set(["no-referrer", "same-origin"]);
        function protect(event) {
            if (!event.isTrusted) return;
            const link = event.composedPath().find(node =>
                node instanceof HTMLAnchorElement || node instanceof HTMLAreaElement);
            if (!link || !link.hasAttribute("href")) return;
            let target;
            try { target = new URL(link.href, document.baseURI); } catch { return; }
            if (!/^https?:$/.test(target.protocol) || target.origin === location.origin) return;
            if (link.relList.contains("noreferrer") || strict.has(link.referrerPolicy)) return;
            if ([...document.querySelectorAll('meta[name="referrer" i]')]
                .some(meta => strict.has(meta.content.trim().toLowerCase()))) return;
            // noreferrer also drops window.opener, which can break sites. Use
            // a link-scoped policy instead. Never add a referrer if a response
            // header or WebKit had already suppressed it: 'no-referrer' only.
            link.referrerPolicy = "no-referrer";
        }
        addEventListener("click", protect, true);
        addEventListener("auxclick", protect, true);
    })();
    """#
}
