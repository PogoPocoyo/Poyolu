# Web rendering and Dark Page

## Two decisions for each main document

1. [WebTab](../Poyolu/WebTab.swift) resolves the per-site preference first. An explicit Off takes precedence over the global default. When Dark Page is on, [PoyoluPageAppearance](../Poyolu/Design/PoyoluPageAppearance.swift) gives the web view, overscroll and scroll view the chosen dark canvas together, without an implicit animation. Browser chrome follows that canvas.
2. [PageScripts](../Poyolu/PageScripts.swift) inspects the document in Poyolu's isolated content world. A site that already paints a dark background keeps its own colours. A light document needs a filter. AMOLED black and Tinted black use separate cached script sources. A transparent page can use a white base behind the filter. The native canvas stays dark in either case.

Keep these decisions separate. Updating the filter must never reset the backing colour to white, even briefly. Never remove a filter for one frame to sample the next.

For a committed website that is already dark, use the actual opaque dark background reported by the existing isolated appearance controller for the WebKit and safe-area canvas. Keep the selected shade before commit, on converted light documents and on ambiguous/transparent backgrounds. Bind reports to the committed document revision, discard stale or bright reports, and keep the same toolbar and safe-area clearance. Reuse the existing style observer; no scrolling listener, capture, blur or additional recurring style reads. This prevents a differently tinted strip at the status bar and home indicator.

## Navigation and recovery

- Prepare dark surfaces before navigation, update user scripts when the destination changes, and check the final URL after a server redirect. Reconcile the canvas on commit and restore the committed page if the active provisional navigation fails.
- Install the appearance script at document start for the main frame. A temporary dark background covers initial parsing. Replace it when the body is ready, with a 160 ms fallback timer for delayed markup. Timers can run late on a busy or suspended page.
- Recheck on relevant stylesheet loads, changes to the preferred colour scheme, the end of background transitions and history restoration. On Back or Forward the native commit delegate reasserts the latest preference, including Off, because a restored document may retain an older script or shade. Reuse a live controller and reattach a detached stylesheet.
- When disabling Dark Page or changing shades, disconnect the old observers, remove event handlers, cancel scheduled work and remove the stylesheet. Do not reload a page just to change its appearance.

## Keep page work bounded

After bootstrap, watch only relevant attributes on the document element and body. Keep the initial change synchronous, combine subsequent updates within a frame and defer sustained bursts of style changes until they settle. Leave ordinary insertions inside an article or feed alone. Do not add a polling timer, a display link, a full subtree observer or repeated native JavaScript round trips for colour detection.

## Known limits and tests

Root and body colours are heuristics. Pages painted entirely by canvas, custom gradients or a nested single-page app can look different from those colours. A site can also change its appearance after loading. Use the per-site switch for an exception. Test images, video, transparent backgrounds, native dark sites and the overscroll area with both shades.

[Browser fixtures](../Scripts/test-appearance.py) use the embedded script, an offline HTTP server and screenshots. They exercise navigation, stylesheet loss, theme toggles, media colour, shade changes, cleanup and the cost of inserting 1,000 elements. The [simulator checks](UIValidation.md) additionally exercise a real WKWebView. A sampled recording cannot exclude flashes on every site or display.
