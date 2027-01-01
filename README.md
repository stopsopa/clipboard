# Clipboard

A multi-clipboard for macOS. It saves copied text and images to a SQLite file you choose, shows the history at the
mouse with a global shortcut, and can pass content through your own scripts. Images can be annotated, cropped
and re-encoded in a built-in editor, and travel as text through places which take only text.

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
| ↩, or click the left third of a row | paste; for an image a small menu asks how (↑ ↓ ↩, or 1 2 3, ⎋ cancels) |
| Space, or click the middle of a row | full preview on / off |
| drag the bar of a text preview, or the image | move the preview |
| drag the grip in the bottom right corner of the preview | resize the preview |
| pin in the preview | keep that preview on the screen, also after the window closes; the next preview opens in a new one, so many can stay. Its close button, or the pin again, closes it |
| ⇥ | in the preview of a text: switch between the text as it is and rendered as Markdown |
| E, or click the right third of an image | open the image editor |
| double click outside the left third | paste |
| → ← | show / hide the versions of an image |
| ⌫ or ⌦ | delete the selected item (✕ in the row asks first) |
| ⌘F (configurable) | search on / off |
| ⎋ | close |

To quit the app use the button in Settings > General (the gear in the bottom left corner of the window opens Settings), or the icon in the menu bar.

## Images

Image rows show the format, the resolution and the file size.

A row has three sections, shown when the mouse is over it: the left third pastes, the middle previews, the right
third edits an image.

**Editor.** A click on the right third of an image (or E) opens it in a window with tools: line, arrow, rectangle, oval, text,
highlighter, pixelate / blur (rectangle or brush), numbered badges, stamps, spotlight, eraser, crop, colour, thickness,
undo, flip and rotate. Crop keeps the ratio, Shift frees it; Shift also makes lines straight and rectangles square.
Below the image: format (AVIF, JPEG, PNG, WebP), quality and size, with the resulting dimensions and file size shown
while you drag. A vertical bar over the image compares both: left of it the image as edited, right of it the
encoded result; drag it, its place is remembered for the next image, like the size and place of the editor window. Nothing is stored until **Save as Version** (⌘S): the result is added under the original as a
version, the original stays untouched. Versions are listed with → and hidden with ←.

**Shapes.** After drawing a shape the select tool (V) takes over, so it can be moved and resized at once: lines by their
ends, everything else by the handles around it. A click anywhere inside a frame or a spotlight picks it, except on
another shape. For the next one pick the tool again, or press its key.

**Text.** With the text tool a click starts a text, a drag draws a box for it in which the lines wrap. The handles around
it change the box, while writing and later when the text is selected; it gets higher when the text needs more room.
Without a box the text wraps at the edge of the image. ⌥ Enter starts a new line.

**Pixelate and blur.** A selected box has handles on all sides and a round knob which rotates it (or ⌥ on a handle), ⇧ in
steps of 15°. The blur made with the slider of a selected area is such a box too: pick it with the select tool.

**Joining images.** ⌘V in the editor puts another image over the one which is edited; the history can be opened over
the editor and pasted from as into any other app. Move the image anywhere: over an edge the canvas grows with it, and at
the edge of the window the view scrolls along. ⌘Z takes back the last change of it, Enter places it, Esc drops it, then the next one can be pasted.

**Selected area.** The area tool (M, or ⌘A for everything) works the same way on a part of the image, and has a slider
for blur. The line under the image shows what the modifiers do at the moment, its button lists all shortcuts:

| mouse | pasted image | selected area |
| --- | --- | --- |
| drag inside | move | move the pixels, ⌥ a copy of them |
| drag a corner | resize with the same ratio, ⇧ frees it | the same with the pixels |
| drag a side | stretch | the same with the pixels |
| ⇧ drag inside | move in one direction | the same |
| ⌃ | clip | change or move only the border |
| ⌥ on a handle, or the round knob | rotate, ⇧ in steps of 15° | the same |
| ⌘ | no snapping to edges and middles | the same |

⌫ deletes the selected shape or erases the area. Esc first drops the selection, then closes the window, and asks when
there are changes. Zoom with a pinch, ⌘ scroll or ⌘+ ⌘−, ⌘0 fits the image into the window.

**Pasting an image.** ↩ or a double click on an image shows a small menu, ↩ again takes the first choice:

1. **Image**: the picture itself.
2. **Path to a temporary file**: the image is written to a file in the private temporary folder of your user
   and its path is pasted, e.g. for a terminal. macOS removes these files on its own after some days.
3. **Text (cpavif_…)**: see below.

**Images as text.** An image can be pasted as the text `cpavif_` followed by an AVIF file written with digits and letters only (base62), so a double click
selects all of it. The text holds the image as it is stored (an image which is not AVIF yet is converted; for
another quality or size save a version in the editor and paste that). Copying such a text anywhere brings the
image back: the item it was made from moves to the top, and only an image the history doesn't know is saved as
a new one. It also works when the text was wrapped into several lines. A small window shows the image at the mouse: resize it to see details (the size is remembered), close it
with its x or Esc.

## Settings file

Everything set in the Settings window is kept in `~/.clipboard/config.yaml`: the database file, the item limit,
both shortcuts, the theme, the size of previews, and all transformer scripts. The app writes the file with a
comment above every setting (its default and possible values), and takes over a change made by hand right
after the file is saved (the file is watched; a switch in Settings > General turns that off, and a small log
there shows every read and write). A file with an error is left alone, and the error is shown in Settings.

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
