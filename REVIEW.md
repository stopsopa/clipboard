# Project review

Date: 2026-12-24. Scope: every file in `Sources/`, `Package.swift`, `scripts/*.sh`,
`.github/workflows/*.yml`. Docs, `xx.ts`, `dist/` and `__linked/` were not read.

Every finding came from reading the code. Findings which are closed (fixed or abandoned) are
in `FIXED.md` with their number, what was wrong and what was done. This file holds only what
is still open.

## Open findings

### 2.5 Text wins over an image on the pasteboard (verify)

`TypeDetector.read` (`Sources/ClipboardCore/TypeDetector.swift`): when a copy has both a text
and a picture, the text is saved and the picture is dropped. That is right for Excel, which
puts a picture of the cells next to their text. The suspicion: some apps put a text (the
address or the name of the image) next to an image copied with "Copy Image", and then the
history gets a line of text where a picture was expected. Not confirmed, no app is known to
do it.

#### How to reproduce

Clipboard must be running. For each app of the list below:

1. Copy an image in that app, the way the list says.
2. Right after it, before copying anything else, run this in Terminal. It prints what the
   app has put on the clipboard, each kind with its size:

   ```sh
   osascript -e 'clipboard info'
   ```

   A picture shows as `«class PNGf»`, `TIFF picture`, `JPEG picture` or `«class jp2 »`.
   A text shows as `string`, `Unicode text` or `«class utf8»`.

3. Open the history window and look at the newest item.

| App | How to copy |
| --- | --- |
| Safari | right click on an image of a page > Copy Image |
| Chrome | right click on an image > Copy Image |
| Firefox | right click on an image > Copy Image |
| Figma | select a frame > right click > Copy/Paste as > Copy as PNG (⇧⌘C) |
| Preview | open an image, drag a selection, ⌘C |
| screenshot | ⌃⇧⌘4 and drag (goes to the clipboard) |

How to read the result:

| `clipboard info` shows | newest item in the history | meaning |
| --- | --- | --- |
| a picture, no text | a thumbnail | fine, this app is not affected |
| a picture and a text | a line of text (an address, a name) | **confirmed** for this app |
| a picture and a text | a thumbnail | not possible with the code as it is; tell me |

For a confirmed app also run `pbpaste`, which prints the text that was saved instead of the
picture. The fix needs to know what that text looks like (an address, a file name, something
else).

What must stay as it is, so try it too: copy a few cells in Excel or Numbers. `clipboard
info` shows a picture and a text, and the history must get the text of the cells.

#### Fix, only for apps which were confirmed

In `TypeDetector.read`:

- When the pasteboard has an image type and a text: the image wins if the text is one line
  and is a URL (`URL(string:)` with a scheme) or looks like a file name with an image
  extension. Any other text wins as today, which keeps Excel and Numbers right.
- Test next to `textWinsOverImage` with both cases.

Known cost of that rule: one cell which holds only an address, copied in Excel, would be
saved as the picture of the cell. That is why it is not built before a real app needs it.

## To try in the running app

The fixes were built and tested where a test reaches them, but nobody looked at them on
screen. In the order of what would hurt most if it were wrong:

| What | How to try | Expected |
| --- | --- | --- |
| one app at a time (2.4) | the app is running: open it again from Finder; `open dist/Clipboard.app` of another build; `xx run` | Settings of the running one shows, no second menu bar icon; `xx run` still replaces the app |
| permissions of the history file (4.2) | `chmod 644` on the history file, start the app; again while it runs, then copy something | a window with the files and the command; "Fix Permissions" closes it and the history is back |
| list in pieces (3.1) | a history above 500 items: scroll to the end, ↓ to the last row, delete far down, open versions far down | the list grows at its end, the selection and the place stay |
| search (3.2) | type quickly in the search field, clear it | results follow the last key, no old result comes back |
| scripts (2.7) | a paste script and a copy script, one which works, one which fails, one which runs out of time | the same as before: result pasted, error shown, time limit reported |
| preview (3.3) | Space on a large image, then quickly ↓ ↓ and Esc | the preview follows the selection, stays closed after Esc |
| editor save (3.3) | save a large image as AVIF | a spinner next to Save, then the version in the list |
| Esc in the text tool (1.2) | editor, text tool, type, Esc | the text is dropped, the window stays |
| settings file (3.4) | change a setting, quit within half a second, start again | the change is there |
| shortcut of another layout (2.1) | `open_shortcut: "cmd+ł"` in `config.yaml` on a US layout | orange warning in Settings > General, the old shortcut works, the file keeps its text |
| same shortcut twice (2.2) | record the open shortcut for the search | a beep, nothing changes |
| too large copy (2.6) | copy a text above 100 MB | "Not saved: ..." in the bottom bar |
| lost history file (2.3) | history on an external disk: eject, copy, mount, copy | the second copy is recorded without "Try Again" |
| limit field (1.5) | change `max_items` in the file while Settings > General is open | the field shows the new number |
| delete with VoiceOver (1.4) | press the delete button of a row with VoiceOver | the first press asks, the second deletes |
| `E` on another layout (6) | Dvorak, select an image, press the key which types e | the editor opens |
| workflows (4.4) | push a branch | the `ci` workflow runs with the pinned actions |
