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
## Features

### Phase 1: foundation
- Essentials page with a bottom address/search bar and a pin grid: pin, rename, reorder, remove.
- Tab card switcher with Normal and Private sections; back, forward, reload. Live tabs keep their web views, so switching doesn't reload.
- Relaunch restores normal tabs' URLs and the selected tab. Private tabs are never written anywhere.
- Quick Peek on link long-press with Open in Tab; the peek inherits the source tab's mode.
- Settings → On Launch: Resume Last Normal Tab (default) or Open Essentials.
- Backups: versioned JSON export/import through Files with a preview and confirmation. Invalid files change nothing. Backups never contain credentials, cookies, history, passwords or Private data.

### Phase 2: tools, privacy, blocking
- ⋯ menu: Find in Page (`UIFindInteraction`), Reader (in-app extraction), translation from Reader (Apple's Translation framework, iOS 18), per-site website dark mode (injected CSS, so results vary by site), Request Desktop Site, optional Force Desktop Layout (wider viewport), per-site zoom (`pageZoom`), Copy Link, Share, Open in Another Browser.
- Downloads panel (`WKDownload`), export to Files, optional default folder. In a Private tab a download is saved only where you choose, and never listed in Downloads.
- History for normal tabs only, with search and Forget This Site (includes subdomains and deletes the site's website data).
- Landscape/fullscreen on iPhone (bar tucks away while scrolling); iPad top bar, keyboard shortcuts and pointer support.
- Content blocking: EasyList, EasyPrivacy, cookie-banner and uBO lists compiled to WebKit content rules, plus cosmetic filters and a set of Poyolu's own scriptlets; list updates, per-site off switch and approximate per-page counts. Unsolicited popups and redirects are blocked; links to other apps ask first (setting for links you tapped). This is not uBlock Origin parity: WebKit rules can't do everything uBO does.
- Private: normal tabs share one persistent store; each Private tab has its own in-memory store. Optional Face ID/passcode lock. Per-site Stay Signed In, and Forget Private Sign-ins.

### Additional privacy controls
- **Private canvas protection** is opt-in. It lightly varies 2D readback, not rendering; the change is consistent per host until the Private session ends. A session-only site exception is under Site Controls. Reload to apply. Subframes, WebGL and workers are not covered.
- **Site permissions** let you block or ask for camera and microphone on HTTPS sites. Location controls require iOS 27; otherwise iOS manages access. Reset clears Poyolu's rules, not system permissions.
- **Referrer trimming** omits the referrer on cross-origin links you tap on newly loaded pages. It is not a network-wide rule and does not cover script-made requests.
- **Global Privacy Control** provides a page signal and adds `Sec-GPC` to app-created HTTPS navigations. It does not guarantee a header on WebKit-generated requests or cover workers.
- **Browser proxy** uses a trusted TLS CONNECT endpoint you provide. It applies after restarting Poyolu, disables direct fallback for proxied WebKit traffic, and disables Poyolu's native Download Video helper. It is not a VPN or a guarantee for UDP or other apps.

### Passwords and passkeys
- **Apple Passwords:** native iOS AutoFill in web forms. Poyolu never reads or copies credentials from Apple Passwords.
- **Passkeys:** iOS allows passkeys in a WKWebView browser only with Apple's `com.apple.developer.web-browser.public-key-credential` entitlement, which Apple grants to approved browsers. A sideloaded build can't have it. Poyolu reads its provisioning profile and shows whether passkeys are available (Settings → Passwords & Passkeys). When they aren't and a site's passkey request fails, Poyolu offers **Open in Safari**. There's no substitute passkey provider.
The browser proxy supports a trusted TLS HTTP CONNECT endpoint you provide. It is not a VPN and does not route other apps.

## Repository layout

```
PoyoluCore/                 Swift package: PoyoluCore, with XCTest tests
Poyolu/                     SwiftUI app (synchronized folder: new files need no project edits)
  Passwords/                Apple Passwords and passkey support
ShareExtension/             Share-sheet extension: open links in Poyolu
Support/                    Info.plists and entitlements
Poyolu.xcodeproj            Xcode 16+ project
.github/workflows/          Manually triggered workflows only
```

## Run the core tests (Arch Linux)

With a Swift toolchain (for example `swift-bin` from the AUR):

```sh
swift test --package-path PoyoluCore
```

Or use Docker/Podman: `docker run --rm -v "$PWD/PoyoluCore:/core" -w /core swift:6.0-noble swift test`.

You can also run them on GitHub: **Actions → Core tests (Linux) → Run workflow**.

## Build the iOS app (unsigned IPA)

1. The workflow must be on the default branch for GitHub to offer "Run workflow".
2. **Actions → Build unsigned IPA → Run workflow.** It uses GitHub's `xcode-27`
   macOS runner (Apple Silicon), runs the core tests, builds the `Poyolu` scheme for `generic/platform=iOS` with signing
   disabled, zips `Payload/Poyolu.app` (with the share extension inside) and
   uploads `Poyolu-unsigned-<run>.ipa` as an artifact. It's stored unzipped, so
   the run page's download gives you the `.ipa` itself. Because the repository is
   public, anyone signed in to GitHub can download it.
3. It never signs, publishes a release or pushes anything. macOS minutes count
   against your GitHub plan; if Actions is blocked by billing, it won't start.

## Sign and install from Linux

An unsigned IPA needs signing for your device:

- **Free Apple ID:** Sideloader, AltServer-Linux, or SideStore on the phone.
  Signatures last 7 days.
- **Paid developer account:** create App IDs for `com.pogopocoyo.Poyolu` and
  `com.pogopocoyo.Poyolu.Share`, enable the App Group
  `group.com.pogopocoyo.Poyolu` for the share extension, make development profiles,
  and sign both the app and the `.appex` with a tool such as `zsign`.

The share extension uses the App Group to open links in Poyolu. Upgrade using
the same signing identity and app ID to preserve local data and allow old
credentials owned by this app to be removed.

Turn on **Settings → Privacy & Security → Developer Mode** on the iPhone.
Never commit certificates, profiles or Apple ID credentials.

## What needs testing on a device

Nothing below has been verified yet.

- The workflow builds (fix compile errors first).
- Phase 1 and 2 behaviours listed above, especially Quick Peek, no reload on tab switch, Private isolation, downloads in Private tabs, blocking on real sites.
- **Passkeys:** the settings screen should say "Not available in this build" when sideloaded, and a passkey sign-in should offer Open in Safari.

### Upgrading from a build with Mozilla sign-in

Poyolu no longer signs in to or syncs with Mozilla. The upgrade removes its
local account tokens, sync cache and Zen Passwords cache, including queued Zen
password edits. It makes no account requests and does not change anything in
Zen. Local tabs, Spaces, bookmarks, Essentials, website data, and shared links
remain on this device.
