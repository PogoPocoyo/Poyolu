# Poyolu

A personal, English-only iPhone browser inspired by how Zen organizes browsing.
Zen and Z Browser are behaviour references only; no code or assets come from them.

- **App:** SwiftUI + WKWebView, iPhone first, with an adaptive iPad layout (iOS 17+).
- **PoyoluCore:** a small Foundation-only Swift package with the app's pure logic
  (address/search parsing, tabs, Essentials pins, launch settings, session
  restore, backups). It builds and tests on Linux without Xcode.

## Phase 1 status: browser foundation

| Feature | Where |
| --- | --- |
| Essentials page with bottom address/search bar and pinned-site grid; pin the current page, rename, reorder (Edit list, or Move Earlier/Later in a pin's long-press menu), remove | `Poyolu/EssentialsView.swift`, `PoyoluCore/.../Essentials.swift` |
| Tabs: card switcher with Normal and Private sections; open, switch, close; back, forward, reload/stop. Live tabs keep their web views, so switching doesn't reload | `Poyolu/TabSwitcherView.swift`, `Poyolu/BrowserModel.swift`, `PoyoluCore/.../Tabs.swift` |
| Relaunch restores normal tabs' URLs and the selected tab (not live page state); Private tabs are never written to disk | `PoyoluCore/.../Session.swift`, `StateStore.swift` |
| Quick Peek: long-press a link to open it in a sheet; Open in Tab moves it into a new tab. Both inherit the source tab's Normal/Private mode | `Poyolu/PeekView.swift`, `Poyolu/WebTab.swift` |
| Settings → On Launch: Resume Last Normal Tab (default) or Open Essentials; search engine choice | `Poyolu/SettingsView.swift` |
| Backups: export/import versioned JSON through Files, preview before replacing, invalid files change nothing | `PoyoluCore/.../Backup.swift`, `Poyolu/SettingsView.swift` |

Private tabs each get their own in-memory WebKit data store
(`WKWebsiteDataStore.nonPersistent()`), separate from normal tabs (which share
the persistent default store) and from each other. Pages that try to open
non-web links (`mailto:`, `tel:`, other apps) ask before leaving Poyolu.

Later phases (page tools, downloads, history, blocking, Face ID, Zen sync,
Send Tab, passwords) are not started. The browser-only WireGuard VPN is deferred.

## Repository layout

```
PoyoluCore/            Foundation-only Swift package + XCTest tests
Poyolu/                SwiftUI app sources and assets (synchronized folder in Xcode)
Support/Info.plist     Extra Info.plist keys (ATS for web content, single window)
Poyolu.xcodeproj       Xcode 16+ project; links PoyoluCore as a local package
.github/workflows/     Manually triggered workflows (no automatic builds)
```

## Run the core tests

On Arch Linux, install Swift (for example `swift-bin` from the AUR, or the
official toolchain from swift.org), then:

```sh
cd PoyoluCore
swift test
```

Without a local toolchain, Docker or Podman works too:

```sh
docker run --rm -v "$PWD/PoyoluCore:/core" -w /core swift:6.0-noble swift test
```

The tests cover URL vs. search parsing, tab rules (mode inheritance, close and
select), pin rename/reorder/remove and persistence, launch settings, session
restore, backup round-trips, invalid imports leaving state untouched, and
private-state exclusion from sessions, saved files and backups.

You can also run them on GitHub: **Actions → Core tests (Linux) → Run workflow**.

## Build the iOS app (unsigned IPA)

1. Merge the workflow to the default branch (GitHub only offers "Run workflow"
   for workflows that exist there).
2. Open **Actions → Build unsigned IPA → Run workflow**. Optionally pick an
   Xcode version (default: the `macos-15` runner's default) and artifact retention.
3. When it finishes, download the `Poyolu-unsigned-<run>` artifact from the run
   page. Artifacts of a private repository are only visible to people with access.

The workflow runs the core tests, builds the `Poyolu` scheme for
`generic/platform=iOS` with code signing disabled, zips `Payload/Poyolu.app`
into `Poyolu-unsigned.ipa` and uploads it. It never signs, publishes a release
or pushes anything. macOS runner minutes count against your GitHub plan; if
Actions is blocked by billing the workflow simply won't start.

With a Mac you could instead open `Poyolu.xcodeproj` in Xcode 16 or later, set
your team under Signing & Capabilities and run on a device.

## Sign and install the IPA from Linux

An unsigned IPA won't install as is: iOS needs it signed for your device.
Common options from Linux:

- **Free Apple ID:** sign and install with a Linux sideloading tool such as
  [Sideloader](https://github.com/Dadoum/Sideloader) or AltServer-Linux, or
  set up [SideStore](https://sidestore.io) on the phone (it needs a pairing file
  made once from a computer). Free-account signatures expire after 7 days, and
  you can have only a few sideloaded apps at once.
- **Paid Apple Developer account:** signatures last a year. Create an App ID
  and a development provisioning profile for your iPhone on the Apple Developer
  site, then sign with a tool such as `zsign` (or the same sideloading tools
  logged in with that account).

Signing tools generally rewrite the bundle identifier
(`com.pogopocoyo.Poyolu`) to one your account owns; that's fine for Phase 1.
On iOS 16 and later, turn on **Settings → Privacy & Security → Developer
Mode** before launching a sideloaded app. Never commit certificates, profiles
or Apple ID credentials to this repository.

## What needs device testing

Phase 1's app code has not been compiled or run yet: there is no Mac in the
loop until the workflow runs. Things to check on a real iPhone:

- The project builds with the workflow (first run may surface compile errors).
- Long-pressing a link opens Quick Peek directly (no system context menu), and
  Open in Tab keeps the peeked page without reloading it.
- Switching between live tabs doesn't reload them; closing tabs selects the
  neighbour in the same section.
- Relaunch with each On Launch setting, including after quitting while a
  Private tab was selected (Private tabs must be gone, the last normal tab back).
- Pin, rename, reorder and remove Essentials; they survive relaunch.
- Export a backup to Files, import it back, and import a broken file
  (nothing should change).
- Private tabs don't share sign-ins with normal tabs or with each other.
- iPad: the bar moves to the top in regular width.
