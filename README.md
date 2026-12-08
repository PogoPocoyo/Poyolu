# Poyolu

A personal, English-only iPhone browser inspired by how Zen organizes browsing.
Zen and Z Browser are behaviour references only; no code or assets come from them.

> **Personal use only.** This repository is public so its builds can run on
> GitHub Actions, but Poyolu is a personal project for its owner. It is not a
> product: there are no releases, no support, and no permission to redistribute
> or publish builds. It signs in to Mozilla using Firefox's public client ID,
> which is only acceptable for one person's own use, and Mozilla may block it.

- **App:** SwiftUI + WKWebView, iPhone first, with an adaptive iPad layout (iOS 18+).
- **PoyoluCore** (`PoyoluCore/Sources/PoyoluCore`): Foundation-only pure logic
  (address/search parsing, tabs, Essentials, launch settings, session restore,
  backups, history, site settings, downloads, link rules, filter lists).
- **PoyoluSync** (`PoyoluCore/Sources/PoyoluSync`): Mozilla account sign-in,
  Sync storage, Zen spaces, Send Tab and the Zen Passwords edit rules, written
  for Poyolu on top of Apple's swift-crypto. Builds and tests on Linux.
- **Mozilla's logins component** (Zen Passwords only): fetched at build time from
  Mozilla's `firefox-ios` repository (MPL-2.0) by `scripts/fetch-mozilla-components.sh`.

The whole app is built, but **none of the iOS app code has been compiled yet**:
there's no Mac in the loop until the IPA workflow runs. The Linux tests below
are the only things that have actually run.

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

### Phase 3: Zen sync and Send Tab
- Settings → Mozilla Account: sign in on Mozilla's own page (WebChannel, OAuth with PKCE, Sync key delivered encrypted to the app).
- Synced Tabs (⋯ menu): your computer appears as a device. Open it to see Zen spaces; open a space to see that computer's tabs in it. Tapping a tab opens a local tab.
- Zen Essentials appear in their own section and never mix with Poyolu's Essentials.
- Sync status and last-updated time.
- Read-only: Poyolu never writes to the tabs, clients or spaces collections, so it can't close, move or overwrite desktop tabs.
- Space membership comes only from Zen's own Spaces records. Zen syncs pinned/Essential tabs per space (and open tabs only if `zen.spaces-sync.normal-tabs` is on). Firefox's open-tabs data has no space information, so an open tab is placed in a space only when its URL matches exactly one space's synced tabs. Everything else is listed under the device, not guessed.
- Send Tab both ways: ⋯ → Send to Device, the share sheet's Poyolu extension (Send to <device>), and tabs sent to Poyolu open when you return to the app. Private tabs are never sent or synced.

Poyolu signs in with Firefox desktop's public OAuth client ID (one constant,
`FxAConfig.defaultClientID` in `PoyoluSync/FxAClient.swift`), because Mozilla
only issues sync-capable IDs to approved apps. Mozilla sees these sign-ins as
Firefox and **could block them at any time**. Personal use only.

### Phase 4: passwords and passkeys
- **Apple Passwords:** native iOS AutoFill in web forms. Poyolu never reads or copies credentials from Apple Passwords.
- **Passkeys:** iOS allows passkeys in a WKWebView browser only with Apple's `com.apple.developer.web-browser.public-key-credential` entitlement, which Apple grants to approved browsers. A sideloaded build can't have it. Poyolu reads its provisioning profile and shows whether passkeys are available (Settings → Passwords & Passkeys). When they aren't and a site's passkey request fails, Poyolu offers **Open in Safari**. There's no substitute passkey provider.
- **Zen Passwords** (opt-in, Settings → Passwords & Passkeys): the logins Zen syncs, through Mozilla's own logins and sync-manager component (the one Firefox for iOS uses).
  - Face ID/passcode before any password is shown; locks again when Poyolu goes to the background.
  - Copy only when you tap Copy, to this device's clipboard only, expiring after one minute. Nothing is logged or backed up; pending edits are kept in the Keychain.
  - **Read-only until a two-way check passes:** Poyolu adds a test login for `poyolu-sync-check.invalid`, you change its password in Zen to a code Poyolu shows, Poyolu sees it and changes it to a second code, and you confirm Zen shows that. Only then do Edit/Add/Delete appear, and the test login is deleted.
  - Edits wait as "pending" until synced. Before applying one, Poyolu pulls the latest logins; if the login changed on another device since you started editing, nothing is overwritten and you choose which version to keep.
  - Edit screens say plainly that changing a saved password doesn't change the password on the website.

Deferred: the browser-only WireGuard VPN (not implemented).

## Repository layout

```
PoyoluCore/                 Swift package: PoyoluCore + PoyoluSync, with XCTest tests
Poyolu/                     SwiftUI app (synchronized folder: new files need no project edits)
  Sync/                     Mozilla account, Synced Tabs, sign-in
  Passwords/                Passkey detection, Zen Passwords (Mozilla's logins component)
ShareExtension/             Share-sheet extension: open in Poyolu or send to a device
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

The share extension and the app talk through the App Group (shared links) and
a shared Keychain group (`<TEAMID>.com.pogopocoyo.Poyolu.shared`, so the
extension can send tabs). Sideloading tools that rename bundle IDs or groups
break that link: the extension then says it can't reach Poyolu, and Send to
Device from the share sheet is hidden. Everything else still works.

Turn on **Settings → Privacy & Security → Developer Mode** on the iPhone.
Never commit certificates, profiles or Apple ID credentials.

## What needs testing on a device

Nothing below has been verified yet.

- The workflow builds (fix compile errors first).
- Phase 1 and 2 behaviours listed above, especially Quick Peek, no reload on tab switch, Private isolation, downloads in Private tabs, blocking on real sites.
- **Mozilla sign-in** completes (Mozilla may reject the Firefox client ID from Poyolu).
- **Zen test profile:** with a throwaway Zen profile signed into the same account, check the PC appears as a device, its spaces and Essentials show, tabs land in the right space or under the device, tapping opens a local tab, and nothing changes on the PC.
- **Send Tab** from Poyolu to Zen and from Zen to Poyolu, plus from the share sheet.
- **Zen Passwords:** turn it on, run the two-way check with the test login, then edit a dummy login (not a real one) both ways before trusting it. Try a conflict: edit the same dummy login in Zen while a Poyolu edit is pending.
- **Passkeys:** the settings screen should say "Not available in this build" when sideloaded, and a passkey sign-in should offer Open in Safari.
