# Read-only desktop Zen sync

## Use it

1. In desktop Zen, visit `about:profiles` and copy the active profile's **Root
   Directory**. The bundled Python exporter requires the system LZ4 library
   (Arch: package `lz4`; no Python packages).
2. Choose an existing local folder **outside** the Zen profile. Export once:

   ```sh
   python3 scripts/zen-desktop-mirror.py --profile "/path/to/Zen profile" --folder "/path/to/snapshot-folder"
   ```

   Add `--watch` to update the snapshot each time Zen writes a new saved
   sidebar, checked every 10 seconds. Starting that process is optional. The
   exporter never edits Zen’s profile or contacts a network service.
3. Transfer **only** `poyolu-zen-tabs.json` into a folder available in iPhone
   Files. For updates without manual copying, use a file provider or folder
   sync that you already trust and have configured on both devices. Poyolu
   does not ship a file-provider service. The JSON contains tab titles and
   URLs in plaintext, which may be sensitive, so choose a private folder.
4. In the patched app, open **Settings → Sync → Open Desktop Tabs → Choose
   Snapshot Folder**. Poyolu reads the latest file when opened or foregrounded
   and when you tap Refresh. The list is grouped into Zen Spaces and
   Essentials. Tapping one opens a normal Poyolu tab; browsing the list,
   connecting, and refreshing don't open tabs or modify Zen or Poyolu pins.
   Disconnect Folder forgets the location and clears the mirror.

The snapshot reflects **Zen's saved sidebar**; it may lag a live browser or
omit tabs Zen did not save there. The export contains only the current
HTTP(S) entry for each eligible tab, with no cookies, credentials, back/forward
history, form data, or closed-tab records. Never copy the raw profile file to
your phone or cloud storage. This does not replace Mozilla bookmark sync,
Send Tab, or Zen Passwords; Apple Passwords/passkeys are unchanged.

## Sources

- Zen’s saved-sidebar format:
  https://github.com/zen-browser/desktop/blob/5375bc1fb2497e4629e756cb13a7b33bbbf26871/src/zen/sessionstore/ZenSessionManager.sys.mjs
- Zen’s tab-to-Space and Essentials fields:
  https://github.com/zen-browser/desktop/blob/5375bc1fb2497e4629e756cb13a7b33bbbf26871/src/browser/components/sessionstore/TabState-sys-mjs.patch
- Apple’s scoped directory access and bookmark guidance:
  https://developer.apple.com/documentation/uikit/providing-access-to-directories
