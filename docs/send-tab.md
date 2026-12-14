# Send Tab over Tailscale (preview)

Send a link from a normal Zen tab to Poyolu or send one from Poyolu back to Zen.
This is separate from Mozilla Sync and from [Desktop Tabs](desktop-sync.md).
It does not move, close, or sync tabs, history, bookmarks, or passwords.
Private tabs cannot use the bridge.

## Set up Arch

1. Connect the iPhone and Arch PC to the same Tailscale network. Clone this
   branch to a stable location. Install Python 3; `qrencode` is optional.
2. In the checkout, run:

   ```sh
   ./scripts/send-tab/helper.py install-native
   ./scripts/send-tab/helper.py serve
   ```

   Keep the helper running, or run it in a user service. It listens on
   **127.0.0.1:17896** only. Zen launches the same file for toolbar requests
   using [Gecko native messaging](https://developer.mozilla.org/en-US/docs/Mozilla/Add-ons/WebExtensions/Native_messaging).
   The host manifest defaults to `~/.mozilla/native-messaging-hosts`, also used
   by native Linux Zen builds. Flatpak and other sandboxed packages may need different host integration.
3. In another terminal, run the following after checking `tailscale serve status`.
   If the PC already uses Serve for something else, don't overwrite it; use a
   different machine or configure a separate tailnet HTTPS endpoint before proceeding.
   The helper pairing accepts the default HTTPS port only in this preview.

   ```sh
   tailscale serve --bg http://127.0.0.1:17896
   ```

   Follow the Tailscale prompt if your tailnet has not yet enabled HTTPS.
   If your operator isn't authorized to run Serve, have the machine admin
   perform that step. Never use **Funnel** for this helper. Serve is
   [restricted to your tailnet](https://tailscale.com/docs/features/tailscale-serve).
4. In Zen, open `about:debugging#/runtime/this-firefox`, choose **Load Temporary
   Add-on**, and select `scripts/send-tab/zen/manifest.json`. Pin the extension
   if you want its button in the toolbar. This preview extension is not signed;
   reload it after restarting Zen.

### Keep the helper running across sessions (optional)

Save the following as `~/.config/systemd/user/poyolu-send-tab.service` and replace
`/absolute/path/to/Poyolu` with the persistent path to the checkout. Then run
`systemctl --user daemon-reload && systemctl --user enable --now poyolu-send-tab.service`.
The helper runs as your user, not root. Close any foreground copy before starting it.

```ini
[Unit]
Description=Poyolu Send Tab helper

[Service]
ExecStart=/usr/bin/python3 /absolute/path/to/Poyolu/scripts/send-tab/helper.py serve
Restart=on-failure

[Install]
WantedBy=default.target
```

## Pair and send

Run `./scripts/send-tab/helper.py pair https://YOUR-PC.YOUR-TAILNET.ts.net --qr`
using the actual HTTPS origin shown by Serve. In Poyolu, go to **Settings → Sync →
Send Tab over Tailscale** and scan the QR, or paste the printed pairing link.
The pairing link is a secret valid for five minutes and one use. Do not post it or
paste it into a web page. Pairing replaces the prior iPhone's credential and clears both inboxes.

- **Zen to iPhone:** open the extension and choose **Send current tab to iPhone**.
  Look under **⋯ → Send Tab Inbox** in Poyolu. Incoming links open only when tapped.
- **iPhone to Zen:** in a normal Poyolu tab, open **Share → Send to PC**. In Zen,
  open the extension and look under **From iPhone**. Opening makes a new background tab.
- When the PC is unreachable, Poyolu retries its local outbox on foreground or
  manual refresh. This preview has no background push, and nothing can be delivered
  while the PC is off. Sent and queued links expire after seven days.
- **Disconnect This iPhone** removes local pairing and queued sends. On the
  **PC**, `./scripts/send-tab/helper.py revoke` invalidates the credential and
  clears both desktop-stored inboxes. This preview supports one paired phone.

The service writes URLs (including their query and fragment) and titles to a
local SQLite file readable by the Arch user and system admin. It does not
fetch those URLs. The iPhone holds the credential in device-only Keychain.
You'll be sending the full link you choose; don't send a password reset or
other link containing a secret. No Tailscale identity headers are used as
authentication; the helper also checks its own random bearer token.
