# Poyolu

A personal, English-only iPhone browser inspired by how Zen organizes browsing.
Zen and Z Browser are behaviour references only; no code or assets come from them.

> **Personal use only.** This repository is public so its builds can run on
> GitHub Actions, but Poyolu is a personal project for its owner. It is not a
> product: there are no releases, no support, and no permission to redistribute
> or publish builds.

- **App:** SwiftUI + WKWebView, iPhone first, with an adaptive iPad layout (iOS 18+).
- **PoyoluCore** (`PoyoluCore/Sources/PoyoluCore`): Foundation-only pure logic
  (address/search parsing, tabs, Essentials, launch settings, session restore,
  backups, history, site settings, downloads, link rules, filter lists).
- **PoyoluSync** (`PoyoluCore/Sources/PoyoluSync`): Mozilla account sign-in,
  Sync storage, Zen spaces, Send Tab and the Zen Passwords edit rules, written
  for Poyolu on top of Apple's swift-crypto. Builds and tests on Linux.
- **Mozilla's logins component** (Zen Passwords only): fetched at build time from
  Mozilla's `firefox-ios` repository (MPL-2.0) by `scripts/fetch-mozilla-components.sh`.

The Swift packages can be tested on Linux. The iPhone app requires the macOS
IPA workflow and device testing.

## Features

### Phase 1: foundation
- Essentials page with a bottom address/search bar and a pin grid: pin, rename, reorder, remove.
- Tab card switcher with Normal and Private sections; back, forward, reload. Live tabs keep their web views, so switching doesn't reload.
- Relaunch restores normal tabs' URLs and the selected tab. Private tabs are never written anywhere.
- Quick Peek on link long-press with Open in Tab; the peek inherits the source tab's mode.
- Settings → On Launch: Resume Last Normal Tab (default) or Open Essentials.
- Backups: versioned JSON export/import through Files with a preview and confirmation. Invalid files change nothing. Backups never contain credentials, cookies, history, passwords or Private data.

### Phase 2: tools, privacy, blocking
- ⋯ menu: Find in Page (`UIFindInteraction`), Reader (in-app extraction), translation from Reader (Apple's Translation framework, iOS 18), per-site website dark mode (injected CSS, so results vary by site), Request Desktop Site, per-site zoom (`pageZoom`), Copy Link, Share, Open in Another Browser.
- Downloads panel (`WKDownload`), export to Files, optional default folder. In a Private tab a download is saved only where you choose, and never listed in Downloads.
- History for normal tabs only, with search and Forget This Site (includes subdomains and deletes the site's website data).
- Landscape/fullscreen on iPhone (bar tucks away while scrolling); iPad top bar, keyboard shortcuts and pointer support.
- Content blocking: EasyList, EasyPrivacy, cookie-banner and uBO lists compiled to WebKit content rules, plus cosmetic filters and a set of Poyolu's own scriptlets; list updates, per-site off switch and approximate per-page counts. Unsolicited popups and redirects are blocked; links to other apps ask first (setting for links you tapped). This is not uBlock Origin parity: WebKit rules can't do everything uBO does.
- Private: normal tabs share one persistent store; each Private tab has its own in-memory store. Optional Face ID/passcode lock. Per-site Stay Signed In, and Forget Private Sign-ins.

### Phase 3: read-only desktop Zen sync
- **Settings → Sync → Open Desktop Tabs** displays the tabs, Spaces and Essentials from a file exported on your desktop. Tapping a tab opens a local tab.
- The snapshot can be refreshed from Files. Poyolu does not write back to Zen.
- See the [desktop exporter setup](docs/desktop-sync.md). The legacy Mozilla sign-in, two-way bookmark sync and Send Tab aren't active in this build.

### Phase 4: passwords and passkeys
- **Apple Passwords:** native iOS AutoFill in web forms. Poyolu never reads or copies credentials from Apple Passwords.
- **Passkeys:** iOS allows passkeys in a WKWebView browser only with Apple's `com.apple.developer.web-browser.public-key-credential` entitlement, which Apple grants to approved browsers. A sideloaded build can't have it. Poyolu reads its provisioning profile and shows whether passkeys are available (Settings → Passwords & Passkeys). When they aren't and a site's passkey request fails, Poyolu offers **Open in Safari**. There's no substitute passkey provider.
- **Zen Passwords** are unavailable while the Mozilla account integration is disabled.

Deferred: the browser-only WireGuard VPN (not implemented).

## Repository layout

```
PoyoluCore/                 Swift package: PoyoluCore + PoyoluSync, with XCTest tests
Poyolu/                     SwiftUI app (synchronized folder: new files need no project edits)
  Sync/                     Desktop tab mirror and dormant Mozilla sync code
  Passwords/                Passkey detection, Zen Passwords (Mozilla's logins component)
ShareExtension/             Share-sheet extension: open in Poyolu
Support/                    Info.plists and entitlements
scripts/                    fetch-mozilla-components.sh
Vendor/                     (git-ignored) Mozilla's Swift package, fetched by the script
Poyolu.xcodeproj            Xcode 16+ project
.github/workflows/          Manually triggered workflows only
```

## Run the core tests (Arch Linux)

With a Swift toolchain (for example `swift-bin` from the AUR):

```sh
swift test --package-path PoyoluCore
```

Or with Docker/Podman. PoyoluSync depends on swift-crypto, so the container
needs network access the first time to fetch it:

```sh
docker run --rm -v "$PWD/PoyoluCore:/core" -w /core swift:6.0-noble swift test
```

79 tests (1 skipped unless `POYOLU_FILTER_FIXTURES` points at downloaded
filter lists). They cover parsing, tabs, persistence, launch settings,
backups and Private exclusion, history and Forget This Site, filter parsing
and rule compilation, Hawk/JWE/Web Push/Sync record crypto against published
test vectors, the sign-in flow, Send Tab round trips, Sync storage against a
fake server, Zen spaces grouping, conditional writes, and the Zen Passwords
conflict and two-way-check rules.

You can also run them on GitHub: **Actions → Core tests (Linux) → Run workflow**.

## Build the iOS app (unsigned IPA)

1. The workflow must be on the default branch for GitHub to offer "Run workflow".
2. **Actions → Build unsigned IPA → Run workflow.** It uses GitHub's `xcode-27`
   macOS runner (Apple Silicon), runs the core tests, fetches Mozilla's
   components, builds the `Poyolu` scheme for `generic/platform=iOS` with signing
   disabled, zips `Payload/Poyolu.app` (with the share extension inside) and
   uploads `Poyolu-unsigned-<run>.ipa` as an artifact. It's stored unzipped, so
   the run page's download gives you the `.ipa` itself. Because the repository is
   public, anyone signed in to GitHub can download it.
3. It never signs, publishes a release or pushes anything. macOS minutes count
   against your GitHub plan; if Actions is blocked by billing, it won't start.

The first run is the first time the app code meets a compiler, so expect to
fix some compile errors. `Poyolu/Passwords/LoginsEngine.swift` is written
against the Mozilla package at the pinned `firefox-ios` commit; if Mozilla's
prebuilt XCFramework download for that commit has expired, bump
`FIREFOX_IOS_COMMIT` in the script and rebuild.

With a Mac you could run `./scripts/fetch-mozilla-components.sh`, open
`Poyolu.xcodeproj`, set your team and run on a device.

## Sign and install from Linux

An unsigned IPA needs signing for your device:

- **Free Apple ID:** Sideloader, AltServer-Linux, or SideStore on the phone.
  Signatures last 7 days.
- **Paid developer account:** create App IDs for `com.pogopocoyo.Poyolu` and
  `com.pogopocoyo.Poyolu.Share`, enable the App Group
  `group.com.pogopocoyo.Poyolu` and Keychain Sharing, make development profiles,
  and sign both the app and the `.appex` with a tool such as `zsign`.

The share extension and the app use the App Group to pass shared links.
Sideloading tools that rename the groups can break that link.

Turn on **Settings → Privacy & Security → Developer Mode** on the iPhone.
Never commit certificates, profiles or Apple ID credentials.

## What needs testing on a device

Nothing below has been verified yet.

- The workflow builds (fix compile errors first).
- Phase 1 and 2 behaviours listed above, especially Quick Peek, no reload on tab switch, Private isolation, downloads in Private tabs, blocking on real sites.
- **Desktop Tabs:** connect a Files folder, tap a mirrored tab, update the snapshot on desktop, refresh on iPhone, then disconnect and confirm the preview clears.
- **Downloads:** send a normal file and a saved video to the same configured folder; Private downloads must still use explicit export.
- **Passkeys:** the settings screen should say "Not available in this build" when sideloaded, and a passkey sign-in should offer Open in Safari.

For deliberate one-link transfers, see [Send Tab over Tailscale](docs/send-tab.md).
