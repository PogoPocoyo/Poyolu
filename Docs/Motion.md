# Motion in Poyolu

## Start with the change the user made

Keep the address field, keyboard and existing results in place. Show new results from the direction of the address bar, let surviving results move into their new positions and let the panel grow within the free space. The panel scrolls if the keyboard or a large font leaves less room. Keep the user's scroll position until the next query.

Use the definitions in [PoyoluMotion](../Poyolu/Design/DesignSystem.swift) for new work. These durations are in milliseconds and describe the intended curve. They do not guarantee a frame rate.

| Change | Token | Timing | Reduced motion or low power |
| --- | --- | ---: | --- |
| Touch down | `press` | 100 | Change opacity without compression |
| Insert a result | `insert` | 180 | Fade |
| Remove a result | `remove` | 140 | Fade |
| Move a result | `rearrange` | 220 | No spring |
| Resize results | `resize` | 280 | Direct layout |
| Open a floating panel | `present` | 250 | Fade |
| Close a floating panel | `dismiss` | 190 | Fade |
| Replace content in place | `fade` | 140 | Keep the transition short |
| Settings page | `page` | 330 | No cascade |
| Address bar position | `pill` | 320 response | Use the simplified path |

## Results and input

- Keep a stable identity for each result. Use one ID for the live web search and one for the calculator. A URL identifies a deduplicated destination. Commands and Settings entries occupy separate namespaces. Never use the current query as the identity of the panel.
- Keep the panel's anchoring frame inside the resize animation. Clip to the available height outside the animation. With a bottom bar the lower edge stays put, even when a long command list suddenly becomes two results. Reverse the anchor for a top bar.
- Animate structural changes to the ID list. A text edit that leaves the same rows visible should update those labels in place. Scope the animation to the affected view so the caret and keyboard do not join a layout transition.
- Show local commands, calculator, tabs and pins immediately. Normal browsing waits 100 ms before searching a snapshot of history off the main actor. Return up to five matches and check for cancellation every 64 visits. Before displaying matches, verify the query, current mode and privacy state. Skip history for commands, empty input and Private browsing.
- Settings and the address command palette share a local search index. Normalize each entry once and normalize each query once. Keep the old matching behavior covered by the [benchmark](../Benchmarks/SettingsSearch.swift).

## Limit recurring work

Keep the Settings animation preference independent from the system settings. Respect Reduce Motion and Low Power Mode even when the user enables the cascade. Cap staggering at six delay steps. Avoid long queues of delayed work during repeated open and close gestures.

The shield can indicate an active filter update. It stays still while idle. Freeze decorative grain and drift for Reduce Motion and Low Power Mode, and stop rendering when the surface is covered or inactive. A keystroke should not redraw a static texture. Pause scrolling decoration while the user is dragging.

## Review

Test both address bar positions. Type slowly, paste a URL, delete quickly, type `>set`, enter `2+2` and tap a row while results change. Verify the action still matches its label and no dismissed menu is reachable with VoiceOver. Repeat with large text, Reduce Motion and Low Power Mode. See [UI validation](UIValidation.md) for the recording checks.

## Card and Space interactions

Use the measured card frame and the selected tab's live image before any saved page preview. The page host retains ownership of the document. A single temporary cover follows the page until an after-screen-updates snapshot completes. Ignore callbacks from older flights. Reduce Motion and Low Power Mode bypass the zoom. Stack previews are capped at two behind the held card. No app-generated feedback on tab or Space changes.

Use a real iPhone to test two-finger drops, repeated reversals, content-process loss, Low Power Mode and the adaptive refresh rate. Compare sustained CPU, GPU, memory, energy and hitch traces against Glass 50862994419. Simulator recordings do not establish those numbers.

### Interactive overview

Track the pinch midpoint and scale directly. Reserve the grid destination for release. Avoid a spring during direct manipulation. Use the shared card curve to settle and the existing fade for the simplified path. A pickup travels from its hit frame to the stack without fading a second instance out of the source. Keep at most two trailing previews. Under Reduce Motion or Low Power Mode, transfer ownership directly and fade only selection emphasis.
