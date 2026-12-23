# Live tabs, profiles and transfers

## Pinch and handoff

Each normal or Private tab owns its WebKit view. The host changes clipping and scale around a fixed-size view. Do not resize the document, recreate it or reload it to enter the overview. The host recognizer checks direction at the minimum zoom level. WebKit keeps outward pinches and zoomed documents. An overview gesture records the content offset, holds it in the scroll delegate and suspends scrolling between UIKit touch deliveries. The gesture epoch invalidates deferred work on cancellation, interruption, a new gesture or teardown.

The grid stays mounted, ignores input and disables scrolling during the pinch. The page follows the two-finger midpoint until release, then settles into the measured bounds. Reduce Motion uses a crossfade. Missing bounds and power saving skip the landing spring. Only an ended gesture past the threshold can commit. The thumbnail belongs to the original tab and document revision. Opening a card keeps its cover until the live view can take over. See [Web rendering](WebRendering.md) for the independent native canvas policy.

## Overview ownership

`SpotOverview.Interaction` has three mutually exclusive states. Browsing has no batch. Picking owns the IDs shared by cards and bulk commands. Holding owns a proposal with the same tab identities, source section, slots, pointer and optional destination. A held ID has an invisible hit slot in the grid so UIKit can keep the original touch. The newest two extra cards provide the visible depth. The counter covers the entire batch. Never insert a new tab or clone a web view for an animation.

A local stack returns to its slots. Only explicit Select Tabs enters picking. The bin must be armed during movement and at release, with every ID still eligible. A second-finger Space preview disables the bin and validates the entire set before a single transfer. Returning to the source pill, leaving the target or losing the gesture cancels. Private holds have no source Space and cannot acquire a destination. A move receipt records affected memberships for Undo. Bulk close has separate normal-only recovery. Swipe exits are tracked per ID, independently of the next interactive swipe.

## Profiles and appearance

The same profile popover serves the start page, page menu and Settings. Changes go through the browser's validated save path. The built-in profile uses the default WebKit store. Each additional profile uses its persistent UUID and owns its Spaces. Display names never identify stores. A Private tab still follows the existing isolated, exception or shared-session policy. Profile switching does not clear website data.

The retired temporary window had no persistent page store. Unknown shortcut strings decode to Off, leaving other toolbar fields intact. The accent is an application preference independent of profile data, Space hues, site appearance and Private session policy. Store the precise opaque sRGB value and derive a contrast-adjusted tint for each appearance.

## Transfers

Library owns one Downloads list. The persisted normal record identifies a file independently of the live request. A transfer phase distinguishes activity, pausing, retry delay and queue state. Private transfers remain separate and only expose anonymous controls during the unlocked session. Never save Private URLs or WebKit resume tokens.

Direct HTTPS transfers use a serial delegate queue per active file. A partial can be extended only with a matching strong ETag, exact 206 byte range, identity encoding and consistent lengths. A 200 response replaces the old data. A 416 response gets a fresh request without Range. A reset retains the old partial until replacement bytes arrive. Failed validation leaves the original bytes intact. The progress callback reports a resume only after writing the first validated append. A serial utility queue handles file placement. While saving, controls cannot cancel or start another copy. WebKit owns its own token behaviour and media tasks have separate progress reporting.

Reject superseded callbacks by attempt or WebKit download identity. Coalesce WebKit progress before dispatching to the main actor. Only active rows read live metrics. A completed list entry and a stored file are distinct. Clearing completed entries keeps files and recoverable failures. Deletion needs explicit confirmation and access to the original folder. A scoped file handle stays alive through preview or sharing.
