# Changelog

## Native video playback

- Added an opt-in AVKit player for compatible visible public HTTPS videos, with shared Liquid Glass controls, adaptive HLS resolution limits and a return to the website.
- Eligible files and clear on-demand streams join the existing download queue. Private tabs, signed media and unsupported or protected streams keep the website player.
- Startup uses immediate user-initiated playback with normal buffering recovery, and records time-to-playing without logging media URLs. No measured speedup is claimed until device testing.

## Settings and tab selection

- Switch profiles beside the overview gear and see current preferences in Settings.
- Tab Islands are retired. Existing pages stay in their Spaces. Selection fades captions and the stack count sits on its upper corner.

## 23 December 2026 · Overview, profiles and downloads

- The live page follows the pinch midpoint until release. The Spaces capsule uses its original neutral border.
- Pinch inward at minimum zoom to preview the overview. Reverse the gesture to return to the page. WebKit and the grid stop scrolling during the gesture.
- Hold a tab and tap more cards to collect them. Release in the same grid for bulk actions, or select another Space and drop to move. Tap the original Space to cancel. Private stacks stay Private.
- Grid, list, pinned and start-page tabs share an animated focus outline with an increased-contrast variant.
- Switch or add profiles from the profile dropdown. Hold a row or use its ellipsis to manage names and auto-clear rules. Default retains its original website store.
- Choose System, a preset or a custom **Accent Color** in Settings → Settings appearance.
- Library separates active, queued, paused, failed, completed and cancelled downloads. Transfers show sizes, speed and remaining time when measurable. A verified byte-range continuation and a fresh restart have distinct labels. Clearing completed entries keeps files and unfinished work.
- Removed Disposable Window. Shortcuts that pointed to it become Off. Incognito and its optional shared session remain available.
- Integrated the native Dark Page edge fix for sites with an opaque dark canvas. Preserved the chosen shade for filtered pages.
- Removed the unused second tab switcher and the duplicate downloads layout. Added recovery, gesture, profile, colour and simulator regression coverage.

See [verification guidance](Docs/UIValidation.md) and [architecture](Docs/Architecture.md).
