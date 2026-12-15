# Poyolu content blocking

Poyolu keeps using the user’s enabled filter subscriptions and WebKit’s native
content-rule lists. A refresh compiles a replacement separately and keeps the
working version until it has a replacement. No page URLs or content are sent
to filter publishers. Publishers only receive the ordinary subscription
download requests.

- Apply publisher conditionals only on known browser capabilities, and apply
  supported cancellation rules (`$badfilter`) across enabled lists.
- Scope request, whole-page and cosmetic exceptions independently. A permitted
  image or script does not disable cosmetic filtering. A page-pattern exception
  matches the top URL; an element-only exception does not allow network traffic.
- Use case flags, exact hostname boundaries, first/third-party and resource
  types, and WebKit's top/child-frame context. WebKit cannot represent every
  exception with overlapping include/exclude scopes; do not expand the exception
  to a wider scope. Rule batches preserve exceptions when split for retry.
- Filter observations and the optional cookie-banner helper run in an isolated
  script world. Existing host-specific scriptlets use the exact initial document
  URL, so they do not follow a redirect to a different path, query or site.
  Turning blocking off for a site still wins; a matching publisher document
  exception also suppresses scriptlets.

## Limits and verification

This is not full uBlock Origin. WKWebView has fewer actions than a browser
extension (e.g. no equivalent for arbitrary response rewriting, procedural
filters or DNS-level CNAME uncloaking here). Unsupported forms are skipped
rather than made broader. The privacy counters are estimates, not WebKit
network logs. Content already loaded before the asynchronously prepared lists
are ready is not retroactively blocked. Sites can infer blocking from resource
failures or hidden elements. The app does not spoof detection tests or bypass
access controls.

- `swift test --package-path PoyoluCore`; the optional actual publisher-list
  test uses `POYOLU_FILTER_FIXTURES`. Set `POYOLU_FILTER_JSON_DUMP` to inspect its
  generated arrays in a native WebKit test. Apple-platform tests compile
  representative batches with `WKContentRuleListStore`.
- `node Support/test-blocker-runtime.js` runs the shipped scriptlet against a
  controlled fixture, including redirected URLs.
- On iPhone: update lists in Settings → Filter Lists, revisit an ad-supported
  page, then switch blocking off for that site and reload. Confirm it returns
  when re-enabled, that other sites are still protected, and that redirects,
  embedded content, sign-ins and downloads behave as expected.

References: [Apple content-blocker rules](https://developer.apple.com/documentation/SafariServices/creating-a-content-blocker),
[WebKit load contexts](https://bugs.webkit.org/show_bug.cgi?id=219001),
[uBlock filter syntax](https://github.com/gorhill/uBlock/wiki/Static-filter-syntax).
