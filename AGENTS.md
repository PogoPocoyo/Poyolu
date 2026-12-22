# Working on Poyolu

Start with the [README](README.md). For a user interface change, read the [interface guide](Docs/DesignSystem.md) and the relevant [design decisions](Docs/DesignDecisions.md). Check [motion](Docs/Motion.md) for interaction work and [web rendering](Docs/WebRendering.md) for page appearance or navigation changes.

- Preserve saved settings, site overrides, tab state and the separation between normal and Private browsing. Keep Advanced as the default for fresh installs. Avoid changing a returning user's preset.
- Reuse the shared components, spacing, type, colours, motion and material policy. Add a shared option when multiple surfaces need it. Record any deliberate exception and the reason in the decision log.
- Keep tap targets at least 44 points where the app controls layout. Check text wrapping, VoiceOver labels and state, Reduce Motion, Reduce Transparency, Low Power Mode and both toolbar positions.
- Keep expensive parsing, indexing and filtering out of SwiftUI layout and off the main actor where appropriate. Bound work, cancel superseded requests and stop decoration underneath covered screens.
- Run the applicable [validation steps](Docs/UIValidation.md). Inspect changed captures before refreshing references. Keep simulator instrumentation in the disposable test checkout. Never put a real browsing history, credential, provisioning profile or private screenshot in a fixture.
- Keep the scope of publication explicit. A request for an IPA can be fulfilled by an unsigned build artifact. Publish a release or change distribution settings only when requested.

## Overview and transfer changes

Read [Architecture](Docs/Architecture.md) before changing gesture ownership, profile storage or recovery. Keep the recognizer on the stable host. Avoid changing WebKit recognizers during UIKit touch dispatch. Validate every held ID at release and keep the source touch mounted. Test reversal, cancellation, a Private hold and two overlapping swipes.

Use the shared focus ring and app accent. Keep original sRGB values when adapting contrast. Preserve unknown shortcut migration and the active profile's store identity. For transfer changes, exercise real staged bytes with the offline transport, including a failed restart. Never present a restart as a resume or drop partial data when clearing completed history.

Keep [feature documentation](README.md), [the changelog](CHANGELOG.md) and the [simulator checks](Docs/UIValidation.md) in sync with observable behaviour. Record the tested commit and distinguish simulator phases from physical multitouch.
