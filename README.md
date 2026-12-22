# Clipboard

A multi-clipboard for macOS. It saves copied text and images to a SQLite file you choose, shows the history at the
mouse with a global shortcut, and can pass content through your own scripts.

Requires macOS 15.4 or newer, Apple silicon.

## Install

1. Download `Clipboard-x.y.z-arm64.dmg` from the [latest release](https://github.com/stopsopa/clipboard/releases/latest)
   and drag Clipboard to Applications.
2. **Run this once, otherwise macOS refuses to open the app** (it is not signed with an Apple certificate):

   ```sh
   xattr -cr "/Applications/Clipboard.app"
   ```

3. Open the app. Settings shows the **Permissions** tab with a button for each permission which is missing.

After every update repeat steps 2 and 3: macOS forgets the permissions of an app signed this way
([RELEASE.md](RELEASE.md), "Signing"). A build from source keeps them.

## Build and run

```sh
swift test
/bin/bash scripts/build-app.sh
open dist/Clipboard.app
```

No `xattr` needed for an own build. With [xx](https://github.com/stopsopa/xx): `xx run`, `xx dev`, `xx stop`
(`xx help` explains them). Releases are described in [RELEASE.md](RELEASE.md).

## Keys

| key | action |
| --- | --- |
| ⌘` (configurable) | open or close the window |
| ↑ ↓ | select |
| ↩ or double click | paste |
| Space or click | full preview on / off |
| ⌫ or ⌦ | delete the selected item (✕ in the row asks first) |
| ⌘F (configurable) | search on / off |
| ⎋ | close |

To quit the app use the gear in the bottom left corner of the window, or the icon in the menu bar.

## Transformer scripts

Add them in Settings > Transformers. Enabled scripts run from top to bottom and each gets the previous one's output.
By default they run when pasting and the history keeps the original. A script set to run when copying changes what is
saved; the system clipboard itself stays as copied.

- **stdin**: the content, UTF-8 text or image bytes.
- **stdout**: the new content. Its type is detected again, so a script can turn an image into text.
- **stderr**: the message shown when the script fails.
- **Environment**: `CLIP_MIME` (e.g. `text/plain`, `image/png`), `CLIP_SOURCE_APP` (bundle id of the app it was
  copied from), `CLIP_PHASE` (`paste` or `copy`).

A file without executable permission or shebang is run with `/bin/bash`. Other executables work too.

**Errors.** A non-zero exit code, a timeout or empty output stops the chain. When pasting, nothing is pasted and the
window shows the error with a "Paste original" button. When copying, the original is saved and its row gets a warning.

Examples: [examples/transformers](examples/transformers).

## The database

```sql
SELECT id, mime, byte_size, datetime(last_used_at / 1000, 'unixepoch') FROM items ORDER BY last_used_at DESC;
```

Text is in column `text`, images are in `data` with their original bytes. The file is **not encrypted**. Content that
password managers mark as confidential is not saved.
