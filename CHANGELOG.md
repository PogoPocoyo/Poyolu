# Changelog

## Settings and tab selection

- Switch profiles beside the overview gear and see current preferences in Settings.
- Tab Islands are retired. Existing pages stay in their Spaces. Only picked captions fade. Release a stack to return it, or drop it on the red bin to close. The menu still offers Select Tabs.

## 23 December 2026 · Overview, profiles and downloads

- The live page follows the pinch midpoint until release. The Spaces capsule uses its original neutral border.
- Pinch inward at minimum zoom to preview the overview. Reverse the gesture to return to the page. WebKit and the grid stop scrolling during the gesture.
- Hold a tab and tap more cards to collect them. Tap a destination Space and drop in its grid to move. Tap the original Space to cancel. Private stacks stay Private.
- Grid, list, pinned and start-page tabs share an animated focus outline with an increased-contrast variant.
- Switch or add profiles from the profile dropdown. Hold a row or use its ellipsis to manage names and auto-clear rules. Default retains its original website store.
- Choose System, a preset or a custom **Accent Color** in Settings → Settings appearance.
- Library separates active, queued, paused, failed, completed and cancelled downloads. Transfers show sizes, speed and remaining time when measurable. A verified byte-range continuation and a fresh restart have distinct labels. Clearing completed entries keeps files and unfinished work.
- Removed Disposable Window. Shortcuts that pointed to it become Off. Incognito and its optional shared session remain available.
- Integrated the native Dark Page edge fix for sites with an opaque dark canvas. Preserved the chosen shade for filtered pages.
- Removed the unused second tab switcher and the duplicate downloads layout. Added recovery, gesture, profile, colour and simulator regression coverage.

See [verification guidance](Docs/UIValidation.md) and [architecture](Docs/Architecture.md).
