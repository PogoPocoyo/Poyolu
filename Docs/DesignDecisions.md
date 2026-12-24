# Interface decisions

## December 2026 · Glass and Dark Page

The baseline was [Shields build 50639373897](https://github.com/PogoPocoyo/Poyolu/actions/runs/50639373897). The comparisons below use the same iPhone 15 Pro Max simulator model, iOS 26.5, synthetic data and default text size. Wallpaper placement can vary. The original personal screenshot was unavailable for comparison.

### Settings

| Previous | Updated |
| --- | --- |
| ![Previous Settings](Comparison/previous-settings.jpg) | ![Updated Settings](VisualReferences/settings.jpg) |

A single outer margin gives more width to the rows. The start of each section and its caption have different spacing. A minimum row height protects the tap area and extra vertical padding lets descriptions wrap. The root fits through About on this device. At larger text sizes the value moves below the title and the chevron stays on the trailing edge. The [large-text reference](VisualReferences/large.jpg) covers this case.

### Site protection

| Previous | Updated |
| --- | --- |
| ![Previous protection sheet](Comparison/previous-shields.jpg) | ![Updated Shields](VisualReferences/shields.jpg) |

The shield is part of the address bar's glass. The icon, accessible value and sheet header reflect the same site policy. The sheet identifies the site, shows activity and then offers controls. Activity counts are estimates. Filters, exceptions, permission choices and reporting keep their existing actions. The default remains Advanced.

| Previous | Updated |
| --- | --- |
| ![Previous Privacy and Protection](Comparison/previous-privacy.jpg) | ![Updated Privacy and Protection](VisualReferences/privacy.jpg) |

Privacy & Protection uses the same navigation, group margins and wrapping rules as the other Settings panes. Each protection level has room for both its name and its explanation.

## Nine areas covered

| Area | Decision | Evidence or follow-up |
| --- | --- | --- |
| Baseline | Use repeatable, synthetic captures from the previous browser and record the source revision. | [Baseline capture source](https://github.com/PogoPocoyo/Poyolu/commit/615f158f8e61b0d0869db140c28dade59997709b) |
| Dark Page | Keep the native canvas dark throughout a navigation, then adapt only pages that need a filter. Reassert preferences when history restores a cached document. | [Web rendering](WebRendering.md) |
| Shared design | Centralise surfaces, fonts, margins, touch targets, press feedback and animation curves. A panel owns its material. | [Interface guide](DesignSystem.md) |
| Suggestions | Animate arrivals, departures, moves and panel height. Cancel obsolete history queries and reuse normalised Settings text. | [Motion](Motion.md) |
| Shields | Share one status model across the address bar, page menu and site sheet. Keep idle symbols still. | [Shield controls](../Poyolu/Privacy/ShieldControl.swift) |
| Settings | Give forms and custom pages the same navigation and safe-area spacing. Retain the flat background and animation preferences. | [Settings](../Poyolu/Spotlight/SpotSettings.swift) |
| Other surfaces | Apply the same motion and spacing to Library, menus, tabs. Use a dark tab placeholder, unmount hidden menu content and suspend decorative Metal work when covered. | [Browser](../Poyolu/Spotlight/SpotBrowser.swift), [Library](../Poyolu/Spotlight/SpotLibrary.swift), [tabs](../Poyolu/Spotlight/SpotOverview.swift), [menus](../Poyolu/Spotlight/SpotMenus.swift) |
| Prevention | Keep a contributor guide, source checks, browser fixtures, reference screens and motion recordings. | [Contributor instructions](../AGENTS.md), [validation](UIValidation.md) |
| Release | Build an unsigned iPhone app with its share extension. Identify the exact source revision and build in the package and record test scope. | [Build instructions](../README.md) |

## Performance evidence

Four macOS Actions runs compiled the production Settings index in release mode. Each measured the median of seven batches of 480 queries. The comparison reuses the same entries and checks all result IDs in order.

| Run | Previous algorithm | Cached index | Reduction in elapsed time |
| --- | ---: | ---: | ---: |
| [50704184275](https://github.com/PogoPocoyo/Poyolu/actions/runs/50704184275) | 66.75 ms | 28.13 ms | 57.9% |
| [50704648349](https://github.com/PogoPocoyo/Poyolu/actions/runs/50704648349) | 47.00 ms | 25.41 ms | 45.9% |
| [50705370416](https://github.com/PogoPocoyo/Poyolu/actions/runs/50705370416) | 86.33 ms | 43.75 ms | 49.3% |
| [50706852538](https://github.com/PogoPocoyo/Poyolu/actions/runs/50706852538) | 65.84 ms | 36.62 ms | 44.4% |

[Browser regression checks](https://github.com/PogoPocoyo/Poyolu/actions/runs/50704184303) exercised both shades on WebKit and Chromium. Each engine and shade completed 14 checks. Appending 1,000 elements inside the test feed caused zero additional calls to the intercepted style reader. Later revisions kept the same appearance code.

The page menu checks media immediately and backs off from 1.2 to 6 seconds while open. In Low Power Mode repeat checks wait 6 seconds. Closing the menu or leaving the active scene stops the task. Motion-sensitive or low-power users get a static decorative background. These changes limit repeated work. A real battery comparison needs matched device runs using the [release checklist](UIValidation.md).

## Release verification

The [iPhone build and test suite](https://github.com/PogoPocoyo/Poyolu/actions/runs/50706852538) and [iPhone 15 Pro Max simulator checks](https://github.com/PogoPocoyo/Poyolu/actions/runs/50706852545) used the same [app revision](https://github.com/PogoPocoyo/Poyolu/commit/1394436dbe53e5ec7a05c46b2e64a902f3227830).

- All 142 core tests passed. The unsigned package contained the arm64 browser and share extension. Its SHA-256 matched the uploaded artifact.
- All five visual references passed, including large text. The 203-frame typing recording had 94 changing frame pairs and zero bright pixels in the two strips around the address field. Two earlier recordings with overlapping results reached 196 and 177 pixels in those same strips. Keep the long-to-short command transition in the fixture.
- During the 236-frame Dark Page recording the brightest frame averaged 28 out of 255 in the central test region. No bright flash was detected in that sequence. This covers the controlled local test pages. Continue checking real sites and physical devices separately.

## Future changes

For each intentional departure, record the affected screen, the concrete problem, the reason for the decision, alternatives considered where useful, and how to verify it. Include a synthetic example or test when the behaviour is easy to regress. Keep personal pages and user information out of captures.

## Tab overview and Incognito

The selected card used to acquire its whole white border during the instantaneous handoff from the live page to its snapshot. A switch to another tab could also show that tab as selected for one run-loop turn before opening it. Hand off the page and selection together and fade only the ring. A closing card owns its exit offset until the animation completes, so another card can respond immediately.

A second finger can add or remove cards and preview a destination Space. Keep the original grid mounted and make no assignment changes until the holding finger releases. The existing Space move preserves order and moves only selected tabs. The existing Select menu remains available.

Grid and list titles omit the site tile and profile name. Site icons elsewhere come from visited pages. A neutral globe covers missing or blocked images, including pages that have yet to load in this launch. The browser holds icons in memory and gives every Private web view its own cache.

Shared Incognito website data must expire, even for sites with saved exceptions. Pause those exceptions while sharing is enabled and keep their saved stores intact. Ask before changing modes with open Private pages because WebKit requires new web views.

## December 2026 · Live overview and recovery

A secondary pickup previously added a preview while the original remained visible. Give the display of that identity to the held stack at pickup. Retain transparent touch slots because removing the source view cancels UIKit's long press. A same-Space release feeds the same selection used by bulk actions.

A native popover can host individual context menus and an accessible management button on each profile row. The Downloads screen lives in Library, where people actually open it. Use a single list so pause, file sharing and removal semantics cannot diverge between two implementations. See [architecture](Architecture.md) for the state boundaries.

## Native video handoff

Keep the existing WebKit player as the default. A page menu action appears for a visible compatible normal-tab video. AVKit owns the native controls and PiP; Poyolu uses its existing glass surface for the close, quality and download toolbar. Limit quality only to offered HLS renditions and preserve the master for adaptive playback. Never copy website credentials, replay signed URLs or use the native path in Private. Keep the page mounted; return to its video position without starting the page automatically. Use native immediate playback after a user action, with conservative Low Power Mode startup. Record time-to-playing only; a comparative real-device test is still required.
