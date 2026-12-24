# Poyolu

Poyolu is a personal English-language browser for iOS 18 and later, built with SwiftUI and WKWebView for iPhone with an adaptive iPad layout. Zen and Z Browser inspired elements of its behaviour. See the [third-party notices](THIRD_PARTY_NOTICES.md) for component credits and licences.

> **Personal use only.** This repository is available for the owner's builds. The project owner grants no permission to redistribute or publish builds. Third-party components retain their own licences. This project has no public support commitment.

See the [changelog](CHANGELOG.md) and [architecture](Docs/Architecture.md) for the latest changes.

## Tabs, Spaces and downloads

- At minimum page zoom, pinch inward to reveal the overview. Move both fingers together to reposition the page before release. Spread your fingers again to stay on the page. Tap a card to open it.
- Hold a card and tap more cards with a second finger. Release in the same grid for bulk selection, grouping and close actions. Select a destination Space and release over its grid to move the stack. Tap the original Space before release to cancel. Undo returns a move to its original Space. The pinned row has a Move to Space command. Private stacks stay Private.
- Hold a Space pill to rename, reorder, recolour, move tabs or relocate everything before deletion. Review Tabs lists exact duplicate URLs and inactive tabs in that Space. You decide which to close or archive.
- Open in New Tab switches immediately. Open in Background keeps the current page. The link menu offers Switch to Existing Tab for exact matches in the current profile and mode.
- Library → Downloads groups active, queued, paused, failed, completed and cancelled items. Expand the queue to change concurrency or pause and resume eligible files. Tap a completed file for Quick Look or use Share. Clear List removes only completed entries and keeps the files. Deleting a file is a separate confirmed action.
- Use Download Public File on a direct HTTPS link for a queued, cookie-free download. Direct files use protected staging and validated byte ranges when available. The Downloads panel lets you pause eligible transfers, prioritise a file, retry, restart, or choose one to six concurrent transfers. Up to two queued transfers per host can run at once. A validated range response shows Resumed. When a server sends a replacement file, the row identifies the restart. An invalid range leaves the partial available for retry or an explicit restart.
- Website attachments continue through WebKit, which may have already started them. WebKit resume tokens live in memory. Some links require returning to the website after interruption. Private downloads require confirmation and export through Files without a history or recovery record. When supported, temporary pause and retry controls are available in Library during the unlocked private session.

## Interface and performance

Start with the [interface guide and screenshots](Docs/DesignSystem.md). The [design decisions](Docs/DesignDecisions.md) explain what changed and why. Follow the [motion guide](Docs/Motion.md) for suggestions, menus and transitions, and the [web rendering guide](Docs/WebRendering.md) for Dark Page and WebKit. Run the relevant [validation checks](Docs/UIValidation.md) before shipping a change.

- Type in the address bar for live results. Type `>` to search commands and Settings. The panel adapts to the keyboard and toolbar position.
- Tap the shield to review site protection, estimated activity, exceptions and permissions. Advanced is the default on a new installation. Existing choices are retained.
- Under Settings → Settings appearance → Accent Color, choose System, a preset or a custom colour. Poyolu adjusts the displayed tint for legibility without overwriting the saved colour.
- Use the profile dropdown on Start, in the page menu or under Settings → Sign-in profiles. Add Profile creates and switches to a new profile. Hold a row or choose its ellipsis to rename an added profile or manage auto-clear rules. History, bookmarks and normal downloads remain shared.
- Settings supports frosted and flat gray backgrounds, optional motion and larger text. The system accessibility and energy preferences also control motion and transparency.
- Dark Page respects per-site overrides and preserves native dark websites. Choose a shade under Settings → Websites.

## Features

### Browsing and organisation

- Open Essentials, pin and reorder sites, and organise tabs into Spaces. Select multiple tabs to move or close them. To move a stack, hold a card, tap more cards with a second finger, tap a destination Space and release over the grid. Tap the original Space before releasing to cancel. Undo a normal bulk close. Private tabs stay out of session restore and bulk recovery.
- Choose the startup view, change the navigation bar and search engine, and use Quick Peek on links. Open the Library for bookmarks, history and downloads.
- Use Find in Page, Reader, translation, Dark Page, desktop layouts, page zoom and Hide Distracting Items. Copy a link, share it or open it in another browser.
- For a visible compatible video in a normal tab, open the page menu → Open in Poyolu Player. AVKit supplies adaptive playback, its system transport controls, supported subtitles and Picture in Picture; the shared glass toolbar has HLS resolution limits and eligible downloads. Private, signed, protected, embedded and unsupported videos keep their website player. The download button respects the video’s no-download hint and uses the existing public transfer queue; a clear on-demand HLS download uses the best available quality. Actual speed depends on the connection and source.
- Export and import versioned JSON backups through Files. Review the preview before confirming. Credentials, cookies, browsing history and Private data are excluded.

### Privacy and site controls

- Poyolu Shields combines WebKit content rules, cosmetic filters, site scripts, clean links, popup controls, cookie banner controls and site permissions. Filter coverage depends on WebKit and the chosen lists. Match counts are estimates.
- Private tabs use isolated stores by default. Under Settings → Privacy & Protection → Incognito, enable “Share website data between Private tabs” for a temporary shared session. Closing the last Private page clears it. Saved sign-in exceptions pause while sharing is enabled. Optional controls include a Face ID or passcode lock and Stay Signed In for selected sites. Private downloads only go to the destination you choose. Forget This Site removes matching history and website data.
- Apple Passwords supplies native AutoFill in web forms. Poyolu does not read Apple's credential store. Passkey support depends on the signed app's entitlements. Check Settings → Passwords. Poyolu can offer Safari when a passkey sign-in fails.

## Repository layout

| Folder | Responsibility |
| --- | --- |
| [Poyolu](Poyolu/) | iOS app, synchronized with the Xcode project |
| [Poyolu/Design](Poyolu/Design/) | Shared material, spacing, typography, motion and page surfaces |
| [Poyolu/Spotlight](Poyolu/Spotlight/) | Browser, suggestions, Settings, Library and tabs |
| [PoyoluCore](PoyoluCore/) | Foundation-only Swift package with logic and tests |
| [ShareExtension](ShareExtension/) | Share links to Poyolu from another app |
| [Support](Support/) | Property lists, entitlements and script tests |
| [Scripts](Scripts/) and [Benchmarks](Benchmarks/) | Regression checks, simulator fixtures and release-mode measurements |
| [.github/workflows](.github/workflows/) | Build, simulator checks and browser fixtures |

## Tests and iPhone builds

Run these commands from the repository root with Python 3 and a Swift toolchain. The design rules also run on their own without Swift by omitting `--benchmark`.

```sh
python3 Scripts/check-design.py --benchmark
swift test --package-path PoyoluCore
```

On Arch Linux a local Swift installation or a Swift container can run the core tests.

~~~sh
docker run --rm -v "$PWD/PoyoluCore:/core" -w /core swift:6.0-noble swift test
~~~

The default branch includes the latest verified update. Development builds on `build/poyolu-efficiency` run the [release workflow](.github/workflows/validate-efficiency.yml) on macOS. It builds the Poyolu scheme for a physical iPhone with signing disabled and packages the app and share extension together. The Actions run retains the unsigned IPA for 14 days. The build number and commit are recorded in the app's property list.

The separate [Build unsigned IPA workflow](.github/workflows/build-ipa.yml) supports manual runs with the branch, runner and Xcode version selected at launch. Leave public pre-release publishing disabled when only a build artifact is needed. Check the test jobs and the [simulator and browser results](Docs/UIValidation.md) alongside the build. Each check has its own trigger.

## Sign and install

Import the unsigned IPA into Feather or another iOS signing tool. Sign the main app and its share extension with compatible profiles. Use the same identity and bundle identifiers when upgrading to keep local data available. The original identifiers are `com.pogopocoyo.Poyolu` and `com.pogopocoyo.Poyolu.Share`. The extension uses `group.com.pogopocoyo.Poyolu` to share links. Keep certificates, profiles and credentials out of the repository.

From Linux, a compatible sideloading tool can sign and install the IPA. With an existing development certificate and profiles, configure a signer such as zsign for both targets. For a development signature, enable Developer Mode on the iPhone when prompted. Test the share sheet and passkey fallback after installation.

### Upgrading from a build with Mozilla sign-in

Poyolu no longer signs in to or syncs with Mozilla. The upgrade removes its
local account tokens, sync cache and Zen Passwords cache, including queued Zen
password edits. It makes no account requests and does not change anything in
Zen. Local tabs, Spaces, bookmarks, Essentials, website data, and shared links
remain on this device.
