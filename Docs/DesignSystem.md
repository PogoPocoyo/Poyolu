# Poyolu interface guide

A browser page gets the full display. The controls float over it and keep their positions when the colour of the site changes. The bottom bar is the default reference orientation. Always check the top bar as well.

## Choose the component by its job

| Need | Use | Source |
| --- | --- | --- |
| Text colour, grouped fill, muted labels and accent | `PoyoluTheme`, also named `Spot` | [SpotStyle.swift](../Poyolu/Spotlight/SpotStyle.swift) |
| Interactive glass | `spotGlass`, `SpotCircleButton` | [SpotStyle.swift](../Poyolu/Spotlight/SpotStyle.swift) and [Glass.swift](../Poyolu/Design/Glass.swift) |
| Floating panels | `spotDarkGlass(PoyoluSurfaces.panel)` | [DesignSystem.swift](../Poyolu/Design/DesignSystem.swift) |
| Rows on an existing panel | `SpotGroup`, `SpotRow`, `SpotLinkRow`, `SpotToggleRow` | [SpotStyle.swift](../Poyolu/Spotlight/SpotStyle.swift) |
| Settings navigation | `PoyoluNavigation` in `SettingsPaneLayout` | [SpotSettings.swift](../Poyolu/Spotlight/SpotSettings.swift) |
| Native forms | `SettingsFormPane` or `poyoluForm()` once | [DesignSystem.swift](../Poyolu/Design/DesignSystem.swift) |
| Timing and typography | `PoyoluMotion`, `PoyoluTypography`, `PoyoluControls` | [DesignSystem.swift](../Poyolu/Design/DesignSystem.swift) |
| WebKit background | `PoyoluPageAppearance` | [Web rendering](WebRendering.md) |

## Material and contrast

Use native interactive glass on supported systems with the Liquid Glass preference. The shared modifier owns the frosted fallback and the solid Reduce Transparency surface. Keep labels readable against both light and dark sites. The bar owns the material behind the shield and reload symbols. A panel owns its backdrop. Rows use a fill and separator and never start independent blur passes. Preserve the Settings flat gray option.

## Measurements in points

| Element | Default |
| --- | --- |
| Screen gutter, space before section, bottom content inset | 16 |
| Row inset | 14 |
| Caption gap | 6 |
| Minimum control touch area | 44 × 44 |
| Simple row minimum height | 48 |
| Customize preview minimum height | 80 |
| Control, group and panel corner radii | 18, 22 and 28 |

The enclosing pane supplies the outer margin. Give multiline rows vertical padding, let the labels wrap, and keep the control on the trailing edge. With large text, move the value below the title. A short decorative icon can sit inside a larger hit target. Keep safe areas separate from the content margin.

## Reference screens

Synthetic iPhone 15 Pro Max captures at default text size, reduced to one image pixel per point. The system keyboard region is excluded from visual comparisons. These references were generated during the design pass and contain no personal browsing data.

| Settings | Protection presets |
| --- | --- |
| ![Settings categories](VisualReferences/settings.jpg) | ![Privacy and protection settings](VisualReferences/privacy.jpg) |
| **Site controls** | **Address results** |
| ![Shields sheet](VisualReferences/shields.jpg) | ![Search results](Comparison/typing.jpg) |

[Review the large-text layout](VisualReferences/large.jpg) and [compare with the previous design](DesignDecisions.md). The address example above shows the keyboard after setup. The [automation reference](VisualReferences/suggestions.jpg) includes the system’s first-run keyboard prompt.

For intentional changes record the reason, inspect the old and new captures side by side and replace only the affected references. See [UI validation](UIValidation.md).

## Accent, profiles and downloads

Use the app tint for active controls, the shared `TabFocusRing` for tab focus and semantic colours for destructive actions. Keep checkmarks and accessible selection traits alongside colour. The ring is an overlay with a dark keyline. Increase Contrast thickens its stroke without changing layout. Preserve site branding, the Private indication and user-selected Space colours.

Use `ProfileDropdown` for the start capsule, menu header and Settings row. The system popover owns its presentation material. The start button uses interactive glass and its normal fallback. Each profile has a context menu and a visible management button for people who cannot long-press.

Downloads uses one inset grouped list under the Library segments. Keep queue configuration collapsed initially. Put the primary action beside each filename and additional commands in its actions menu. Resolve folder access only after the user chooses a file action.
