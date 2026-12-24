# Checking interface changes

Start in a clean checkout at the repository root. The release and simulator workflows build separate targets. Only the simulator uses scripted interactions. Test images use synthetic data.

## Automated checks

| Run | Coverage | How to interpret it |
| --- | --- | --- |
| [Release and core](../.github/workflows/validate-efficiency.yml) | Swift package, page scripts, filter fixtures, Settings benchmark, shared controls and physical iPhone build | Check both jobs. An IPA can exist even when a test has failed. |
| [Dark Page](../.github/workflows/dark-page.yml) | WebKit and Chromium, both shades, served from loopback | Compare the actual filter state, canvas pixels and media colours. Check restoration, cleanup and zero extra colour reads during ordinary feed updates. |
| [Interface](../.github/workflows/visual-checks.yml) | iPhone 15 Pro Max, dark appearance, default and accessibility text, eleven screenshots and two recordings with final stills | Inspect the images as well as the numeric checks. Download the visuals within seven days. |

App changes on `build/poyolu-efficiency` trigger simulator checks. The browser suite also watches the appearance code and its fixture. Markdown changes alone do not build an IPA. Keep these triggers in sync when moving code or changing the active branch.

### Tab and download regression pass

Use synthetic profiles with three Spaces, a multi-selection, pins, duplicate URLs, and a private session. Check both toolbar positions, all card sizes, list layout, Reduce Motion, Reduce Transparency and Low Power Mode.

- Reverse 50 card transitions on light and dark fixtures, including forms, zoomed content, slow pages and a terminated WebKit process. Check the exact tapped position and every recorded handoff. Verify live scroll and form fields survive when the content process stays alive.
- Swipe 20 cards away rapidly. Lift a card, pick 1, 5 and 30 tabs in reverse order, preview another Space, cancel, repeat and drop. Undo and verify order, pins, names, collapsed state and profile boundaries. Test lock and background interruptions.
- Check Review Tabs exclusions, explicit duplicate switching, both link opening modes, and relocation of folders, bookmarks, archived tabs  into a non-default Space.
- Verify fresh and legacy download records, throttling, multiple simultaneous queue starts, change of network, server ranges, changed validators, expired links, unavailable folders, low storage and relaunch. Compare completed fixture bytes. Check temporary private exports, lock and cancellation. Inspect history and recovery data for private URLs.
- Use Instruments on iPhone 15 Pro Max to compare hitch times, peak and settled memory, energy and idle work to build 50862994419. Record the iOS version, thermal state, display settings and test counts.

### Local checks

```sh
python3 Scripts/check-design.py
python3 Scripts/check-design.py --benchmark
swift test --package-path PoyoluCore
```

The first command checks source conventions. The second needs a Swift toolchain and compiles the real Settings index with optimisations. It verifies unique identifiers, compares the ordered results of 16 queries to the previous algorithm, and alternates the execution order over seven batches of 480 queries. It fails if the new median exceeds 125% of the reference. The fixture includes diacritics, repeated prefixes, an empty query and missing matches.

For browser fixtures install the versions pinned in the workflow in a temporary environment. Set `CHROME_BIN` to the Chromium executable on your system.

```sh
python3 -m venv /tmp/poyolu-browser
source /tmp/poyolu-browser/bin/activate
python3 -m pip install playwright==1.55.0 pillow==11.3.0
python3 -m playwright install webkit
ENGINE=webkit python3 Scripts/test-appearance.py
CHROME_BIN=/usr/bin/chromium python3 Scripts/test-appearance.py
```

On a Mac with Xcode and an iOS simulator runtime, run `bash Scripts/visual-checks.sh` from the committed revision. It creates a disposable simulator and a temporary archive of HEAD, disables filter downloads and moving wallpaper for the fixtures, and serves the test pages on loopback. It writes captures to `visuals/` and removes the simulator at exit. Use an empty output directory for each run.

On another machine with Pillow and FFmpeg, run `python3 Scripts/check-visuals.py /path/to/unpacked/visuals`. Add `--screens-only` for just the stills.

### What the checks measure

- The screenshot comparison resizes to 430 × 932, excludes the status bar, excludes the keyboard in suggestions and focuses on the visible sheet for Shields. Subtracting a blurred version of the image removes broad changes to the underlying wallpaper. This preserves the positions of text, dividers and icons. The mean detail error must stay below 7 and fewer than 4% of pixels may differ by at least 45 levels. A separate contrast check catches blank surfaces.
- Settings must also differ when Dynamic Type is raised to Accessibility 2. The large-text reference specifically catches detached chevrons and cut-off labels.
- The Dark Page recording traverses a native dark page, a light page, reload, Back, Forward and a late background change. Every decoded frame must keep the central test area below 110 on a 0–255 brightness scale. The recording starts after the first dark page has loaded. The browser fixtures separately cover startup.
- Confirm the recorder captures the full sequence. A slow simulator can take several seconds to attach its video encoder. The fixture waits for startup before signalling the app to begin.
- The typing recording changes the query ten times. More than ten adjacent frame pairs must visibly change in the results area. This detects a hard swap with no intermediate motion. It is a smoke test and cannot certify frame pacing on a phone.
- Every recorded typing frame also gets checked at one pixel per point. The simulator records the top of the address field in the fixture. The gaps above the field and between the field and the keyboard must stay clear while the command list shrinks. A cluster of 30 or more bright pixels in either strip triggers review. If the fixture moves to a different toolbar or keyboard, update its geometry and recheck a recording with a known overlap.

### When a check fails

Open the affected capture and its [reference](VisualReferences/). Confirm the same device, display scale, appearance, text size and keyboard state. Compare the changed elements with the [design guide](DesignSystem.md). Fix the layout or isolate the cause of variation. For an intentional change, update only the affected reference from a reviewed capture, document the reason and show that the check still rejects a known broken layout.

## On-device release checklist

- Switch between light and dark sites, both Dark Page shades and a site with an explicit Off override. Reload, swipe through history, cancel navigation, resume the app and switch tabs. Check the top and bottom edges during overscroll, rotation and tab restoration.
- Type, paste, clear and select suggestions rapidly in both toolbar positions. Test a long URL and a long Settings value. Switch into Private browsing mid-search and verify normal history does not appear. Test VoiceOver focus while a row moves.
- Check Shields while protected, updating, customised and off. Compare site actions with Settings, check the permission controls and verify the screen reader announces state without reading decorative icons twice.
- Open Settings from the menu and a command. Try larger text, long captions, narrow landscape height, both background choices and motion disabled. Check Back, Done, keyboard dismissal, section separation and the last row.
- Verify Privacy & Protection, Library, multi-select and bulk Undo. Check for a lit or tappable menu after dismissal. Try Reduce Transparency, Reduce Motion and Low Power Mode independently and together.
- For power and latency measurements use a signed Release build and the previous build on the same phone. Match brightness, thermal state, network, tabs, wallpaper and power mode. Alternate runs with the same URLs and queries. Compare median load time, frame hitches, idle CPU/GPU activity, wakeups and energy in Instruments during idle, typing, navigation and Settings. Keep low-power results separate. Simulator timings and desktop microbenchmarks cannot establish battery savings.

## Tab and Incognito regressions

Run `swift test --package-path PoyoluCore` for swipe state, held selection, group membership, settings migration and session lifetime. The native WebKit cookie test runs on Apple platforms. In the browser fixture environment, run `python3 Scripts/test-site-icons.py` and `ENGINE=webkit python3 Scripts/test-site-icons.py`. They use synthetic icons served over loopback.

On an iPhone, use synthetic sites with different icons, editable forms and a test login.

On hardware, pinch off-centre, move both fingers sideways at constant separation and reverse. Verify the same page point stays under the midpoint, then release to check landing and cancellation. Change accent and verify the Spaces capsule stays neutral.

1. Record opening the grid by button and pinch, then opening a different card. Check the handoff frame by frame. The selection ring should fade in once and remain visible on the selected card. Repeat with a pinned card, list layout, Reduce Motion and Low Power Mode.
2. Flick two neighbouring cards in quick succession before the first disappears. Cancel a third swipe. Check the remaining card, Recently Closed and bulk Undo.
3. Hold a card, tap others out of order, tap a Space, then release over its grid. Verify the same forms, order, pin positions and Space assignments. Repeat with a tap back to the source, an interrupted hold and a release outside the grid. Each cancellation must leave both Spaces unchanged.
4. Check pinned cards, the page menu, share sheet, back history, Library and suggestions. Look for a globe when no valid icon exists. Verify grid and list titles omit the icon and profile. Visit a distinct icon in Private and check that it never enters the normal cache or restored session.
5. On a site without a saved exception, set distinct cookie and local storage values in normal and Private tabs. With sharing off a second Private tab starts empty. With sharing on it sees only the Private values. Test link previews, closing one tab, closing the final page with a blank start page left, bulk close and Close All. Reopen immediately and check that only normal data survived. Check cancellation of the reload prompt and confirm saved exceptions pause while sharing is on.

## Overview update checks

Run the core tests with the filter fixture. The hold tests cover stable identity, same-grid selection, explicit cancellation, missing IDs and Private boundaries. The network fixture exercises actual files and a synthetic URL transport on Linux and macOS. Check both the reported outcome and file contents. The native WebKit cookie test runs only on Apple platforms.

The simulator fixture now drives begin, change, reverse, cancel and commit through the production pinch handler on a long loopback page. It attempts to change WebKit's offset while locked, checks the retained form, scroll offset and view identity, and verifies the underlying colour against the document. It also decodes a legacy shortcut and checks other toolbar fields. Review the pinch, Appearance, profile popover and Downloads captures manually. No simulator hook or synthetic download is installed in the Release app.

A scripted phase sequence does not reproduce UIKit's real two-finger recognizer negotiation. Check web page panning, grid momentum, rapid re-entry and the drag stack with physical touches. Measure power, retained WebKit memory and ProMotion frame pacing on the phone.

## Native video checks

Use only own/public-domain test clips served via HTTPS. Verify the native action appears for a visible normal-tab MP4/HLS, not blob, signed, protected, hidden or Private media. On an iPhone, open at a nonzero playhead, compare native time-to-playing and stalled playback with the website over the same Wi-Fi and constrained network, and check return position, repeated open/close, native captions, speeds, AirPlay and PiP. Verify Auto and offered HLS quality caps, no quality choice for a single file, the no-download hint, direct file queue retry/pause and clear VOD stream download. Live or protected HLS must retain fallback; no real browsing data in logs. Test both material preferences, large text, Reduce Transparency, Reduce Motion and Low Power Mode. Linux scripts cover detection and pure policy, not AVKit rendering.
