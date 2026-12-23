# Extension: image editor, sub-images and the `cpavif_` string

The plan of the image editor, versions of images and the `cpavif_` text. **It is implemented**, with the
recommended answer taken for every question at the end; "Status" lists what differs from the plan. How the code
is organised is described in `CONTEXT.md`.

## Status

| part | state |
| --- | --- |
| format, resolution and size in image rows | done |
| versions (sub-images) with the sublist | done; shown with → or the "▸ 3" button of the row |
| editor: line, arrow, rectangle, oval, text, crop, colour, thickness, undo | done; the button is called "Save as Version" |
| export: quality, size, format, live result | done for AVIF, JPEG, PNG and WebP (WebP by the bundled libwebp, as macOS cannot write it) |
| comparison bar over the image: edited left, encoded result right | done, added after the plan; starts 10 % from the right, its place is remembered |
| `cpavif_` text on paste, image from a copied text | done. No quality setting: an AVIF image is written as it is, others are converted at a fixed quality; a copied text finds the item it was made from instead of saving a second image. **Changed after the plan:** no switch and no image + text in one paste. Pasting an image shows a menu: image (default), path to a temporary file, or the text. **Base62 instead of base64** (section 4 below is outdated in this): digits and letters only, so a double click selects the whole text; spaces and line breaks inside are ignored |
| preview at the mouse when a token was copied (A) | done |
| preview of a selected token through Accessibility (C) | done as an experiment, off by default (Settings > General). Not yet tried in real apps |
| macOS Service (B) | not done |
| freehand drawing | not done (question 3) |

Automated tests cover the codec, the shapes, crop, the token and the database. The windows were driven with
synthetic mouse and key events. Not tried by hand: the editor with a real mouse, what other apps take from a paste
which has both the image and the text, and the preview of a selection.

## What is wanted

1. Rows of images in the list show the format and the resolution.
2. Pressing an image row opens an editor window: the image in the center, tools around it (line, rectangle, oval,
   text, crop, colour, thickness), like Preview of macOS. preesing with mouse opens a window, pressin spacebar opens preview like in default text
3. Under the image: a quality slider, a size slider with the dimensions before and after, and the output format
   (AVIF by default, WebP, JPEG, PNG). Transparency is kept where the format can.
4. Everything is in memory until **Save**. Save adds the result as a sub-image of the original, so an image in the
   list gets its own sublist. original image in the list is intact. we have to have way to manage these subimages. modify further (just open window and go on with it), delete subimage, and pick subimage when pasting
5. Crop keeps the ratio by default, dragging with Shift frees it.
6. Pasting an image puts on the clipboard the image and also the string `cpavif_<base64 of the AVIF file>`.
   Copying such a string anywhere stores it in the history as an image. so basically it's just kinda transport format for pasting into text
7. Selecting such a string in any app shows the image next to it, without copying. Yes that is interesting idea and I wonder if it is possible in mac

## What was measured on this Mac

Done with throwaway scripts before writing this plan (macOS 26.6, source: a 2222 × 1740 screenshot with a
transparent area).

| question | result |
| --- | --- |
| can macOS write AVIF | yes (ImageIO), with transparency, 0.06 - 0.16 s per encode |
| AVIF quality range | 0.05 - 0.99 works, **1.0 fails**: there is no lossless AVIF |
| can macOS write WebP | **no**, it only reads it. Needs the libwebp library as a new dependency |
| JPEG, PNG | yes. JPEG drops transparency, PNG keeps it |
| size of the string | quality 0.5: 43 KB file = 58 000 characters. Quality 0.8: 70 KB = 94 000 characters. PNG of the same image would be 454 000 characters |
| reading the selection of other apps | iTerm2: text and its position on screen readable. Brave: position readable, text not directly. VS Code, Chrome: nothing exposed without extra steps |

Consequences: live sliders are realistic (an encode is faster than a frame of dragging needs), AVIF is the right
default for the string, WebP costs a dependency, and point 7 can't work in every app.

one slider to control quality andother resizing image with live preview of final dimentions, all in memory happening live only when we save we capture the final image

## 1. Format and resolution in the list

Right side of an image row, left of the "x": `AVIF  2222 × 1740  43 KB`. `mime`, `width`, `height` and
`byte_size` are already in the database, only `ItemSummary` and `ItemCell` change. No risk, can be released alone.

yes showing size of an image is also very desired next to the resolution

## 2. Sub-images

Schema, as migration `v2`:

```sql
ALTER TABLE items ADD COLUMN parent_id INTEGER REFERENCES items(id) ON DELETE CASCADE;
CREATE INDEX items_parent_id ON items(parent_id);
```

Rules:

- A saved version is a normal row with `parent_id` set. One level only: editing a sub-image saves a sibling, not
  a grandchild.
- The list shows top-level items as today. An image with versions gets a disclosure arrow and a count; → expands,
  ← collapses, versions are indented rows under the parent, newest first.
- Deleting the parent deletes its versions (the "Delete?" button says how many). Deleting a version deletes only
  it.
- The item limit counts top-level items; versions leave together with their parent.
- Pasting a version moves its parent to the top.
- `hash` stays unique: the hash of a version includes the id of its parent, so a version identical to another item
  is still allowed.

  removing main image from the list removes attached subimages

## 3. The editor window

A normal window, not a panel like the popup: the text tool needs the keyboard and the window should stay open while
other apps are used. Consequence: opening it activates Clipboard, so the popup closes and the app the user came
from is no longer frontmost. After Save the user pastes the new version from the list as usual.

```
┌──────────────────────────────────────────────────────────────────────┐
│ ↖ select  ╱ line  ▭ rectangle  ◯ oval  T text  ⌗ crop │ ● colour  ━ thickness │ ↶ ↷ │
├──────────────────────────────────────────────────────────────────────┤
│                                                                      │
│                         the image, fit to window                     │
│                                                                      │
├──────────────────────────────────────────────────────────────────────┤
│ Quality ━━━━━●━━━  60       Size ━━━━━━━●━  80 %   2222 × 1740 → 1778 × 1392 │
│ Format [AVIF ▾]             Result: 38 KB (original 340 KB)          [ Save ] │
└──────────────────────────────────────────────────────────────────────┘
right bottom corner, dragging size of the window -> I can change size of the window
```

Tools:

| tool | behaviour |
| --- | --- |
| select | click a shape to select, drag to move, handles to resize, ⌫ deletes it |
| line | drag from start to end. Shift = horizontal, vertical or 45° |
| rectangle, oval | drag a box. Shift = square / circle. Outline only, fill is a possible later option |
| text | click to place, type, drag to move. Colour and size from the toolbar |
| crop | a frame with 8 handles. **Keeps the ratio of the image by default, Shift frees it.** ↩ applies, ⎋ cancels |
| colour, thickness | apply to the selected shape and to the next ones |
| undo, redo | ⌘Z, ⇧⌘Z, for every step including crop |

Shapes stay separate objects (movable, editable) until Save. Save flattens them into the pixels; a saved version
can't be un-annotated, but the original stays in the list.

Export controls:

- **Quality** 5 - 99. Disabled for PNG. 
- **Size** 10 - 100 % of the current (cropped) size, with `before → after` in pixels next to it.
- **Format**: AVIF (default), WebP, JPEG, PNG.
- **Result**: the size of the encoded file, updated while dragging (debounced, an encode takes ~0.1 s).
- The canvas shows the encoded result while a slider is dragged, so the loss of quality is visible, not guessed.
- JPEG has no transparency: transparent areas become white.

Code: the encoder goes to `ClipboardCore` (`ImageCodec`: scale, encode, decode, with tests for every format and for
transparency). The shapes model and its rendering to a bitmap also go to Core, so flattening is testable without
UI. Only the window, the canvas view and the toolbar live in `ClipboardApp/Editor/`.

## 4. The string `cpavif_...`

this could be configurable but by default keep it like cpavif_

Format: `cpavif_` followed by the AVIF file in base64. Proposed: the URL-safe alphabet (`-` and `_` instead of `+`
and `/`), no `=` at the end, no line breaks; the decoder accepts the standard alphabet too.

ideally I would like to encode it in the way doubliecliking on that string will select it all in all applications
but I know some apps behave weird

so I hope that will not cause  problems with - and _ at the end that doubleclicking on such cpavif_[base64]_-
will select last - and _

if not then we have to find the solution

**Pasting an image** writes one clipboard entry with several representations:

| representation | content |
| --- | --- |
| image in its own format + PNG | as today |
| plain text | `cpavif_...`, always AVIF: an image stored in another format is converted for the string |

The receiving app decides which one it takes, this app can't control it:

| target | expected |
| --- | --- |
| image editors, Finder, Preview | the image |
| terminals, code editors, plain text fields | the string (tens of thousands of characters) |
| chat apps, mail, browsers | varies by app, has to be tried in the ones you use |

**Copying a string**: when the whole copied text (trimmed) is one `cpavif_` token which decodes to a valid image,
the monitor stores the image instead of the text. An invalid token stays text. Limits against abuse: maximum
length of the text and maximum pixel size of the decoded image.

Code: `CpavifToken` in Core (encode, parse, limits, tests), one branch in `PasteboardMonitor`, one more
representation in `Paster.representations`.

## 5. Preview of a selected string in any app

There is no macOS event "the user selected text". Three ways, from the cheapest:

| | how | where it works | permission | automatic |
| --- | --- | --- | --- | --- |
| A | **copy**: ⌘C on the selected string. Point 4 already turns it into an image; add a small preview shown for a moment at the mouse | every app | none new | no, needs ⌘C |
| B | **macOS Service**: right click > Services > "Show cpavif image", or its own shortcut | native apps only, not Electron apps | none | no, needs a click |
| C | **Accessibility**: after every mouse-up and selection change read the selected text of the focused app, and if it is a token show the image at the position of the selection | only apps which expose the selection: iTerm2 yes, Brave partly, VS Code and Chrome not without extra steps | Accessibility, already granted for pasting | yes |

About C:

- **No new privilege**: it uses Accessibility, which the app already needs. Not needed: Screen Recording, Input
  Monitoring.
- But the meaning of the permission grows: today the app uses it only to press ⌘V, with C it would read the
  selected text of every app all the time. It would look only at the first 7 characters and store nothing, yet it
  should be an opt-in switch in Settings, off by default.
- Coverage is the weak point. Electron and Chromium apps (VS Code, Slack, Chrome, Brave) switch their
  accessibility tree on only on demand. It can be requested per app; whether that is reliable and how much it
  slows those apps has to be tested before promising it.
- A token is tens of thousands of characters. Selecting it exactly by hand is unlikely; double click selects it
  only where the app treats the token as one word, which is the reason for the URL-safe alphabet.

Recommendation: A first (it comes almost for free with point 4 and works everywhere), then C as an experiment
behind a switch, measured app by app. B only if C disappoints.

## Permissions

| feature | permission |
| --- | --- |
| list info, sub-images, editor, export | none |
| `cpavif_` on paste and on copy | none new (the same as today) |
| preview on copy (A) | none new |
| preview on selection (C) | Accessibility, already required; new use of it, so opt-in |

## Order of work

Each step can be released on its own.

1. Format, resolution and size in image rows.
2. `ImageCodec` in Core: scale + encode to AVIF / JPEG / PNG (+ WebP if decided), tests.
3. Migration `v2` and the sublist in the popup.
4. Editor window: canvas, crop, export controls, Save. Then shapes: line, rectangle, oval, text, undo.
5. `cpavif_`: token in Core, decoding on copy, string on paste.
6. Preview at the mouse when a token was copied (A).
7. Experiment: preview on selection through Accessibility (C), behind a switch.

## Questions

1. **WebP** needs a new dependency (libwebp), macOS can't write it. Add it, or leave WebP out for now?
   Recommended: leave it out of the first version, AVIF is smaller and already works.
2. **What opens the editor?** Today one click on a row shows the preview and a double click pastes.
   Recommended: for images one click opens the editor instead of the preview, Space still shows the quick preview,
   double click still pastes.
3. **"Line" tool**: only straight lines, or also freehand drawing and arrows? Recommended: straight line + arrow
   in the first version, freehand later.
4. **The string on every paste?** A paste of an image into a terminal or a code editor would insert tens of
   thousands of characters. Recommended: a switch in the top bar of the popup ("image + text"), remembered, so it
   can be turned off for a moment.
5. **System clipboard after copying a token**: should the app also replace the text on the system clipboard with
   the image (so ⌘V right after pastes the image), or only store the image in the history? Recommended: only the
   history, the app never changes what you copied.
6. **Token inside a longer text** (a token in the middle of a copied paragraph): ignore, or extract the image?
   Recommended: ignore, only a text which is exactly one token becomes an image.
7. **Quality of the string**: the stored AVIF as it is, and for other formats a conversion at which quality?
   Recommended: a setting, default 60; PNG screenshots become ~10 times smaller.
8. **After Save**: keep the editor open, or close it and show the list with the new version selected?
   Recommended: close and show the list, so the next step (paste) is one key.
9. **Limits for decoding a token**: proposed 5 MB of text and 16 000 pixels per side.
