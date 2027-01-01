# Context for AI sessions

What this app is, how the code is laid out, and how to change it without breaking the parts that are easy to
break. Read this before touching the code. Rules for working in the repository (style, commits, allowed commands)
are in `AGENTS.md`, user-facing usage is in `README.md`, releasing is in `RELEASE.md`.

`PLAN.md` is the original plan and is partly outdated (see "Differences from PLAN.md" at the end). `EXTENSION.md`
is the plan of the image editor, versions and the `cpavif_` text, with the decisions taken. This file wins.

## What the app does

Clipboard is a multi-clipboard for macOS, a replacement for Copy 'Em:

- records every copied text and image into one SQLite file, chosen by the user in Settings
- a global shortcut (default ⌘`) opens the history in a floating window at the mouse
- the user picks an item and the app pastes it into the app they were working in
- user-defined scripts ("transformers") can change the content when pasting or when copying
- images can be annotated, cropped, scaled and re-encoded in an editor; the result is a "version" of the image
- an image can travel as text (`cpavif_` + an AVIF file in base62) and is recognised again when copied
- menu bar app without a Dock icon (`LSUIElement`), not sandboxed, not for the App Store

Requires macOS 15.4+ (first version with `NSPasteboard.accessBehavior`), Apple silicon.

## Commands

`xx.ts` is the menu of commands of the project (see the `xx` skill for how to call it without a terminal):

| command | what it does |
| --- | --- |
| `xx run` | release build, then replaces the running app. For everyday use |
| `xx dev` | debug build attached to the terminal, ctrl+c quits the app |
| `xx stop` | quits the app |
| `xx permissions` | release build, signs the copy in `/Applications` like `dist/`, removes the Accessibility permission, restarts the app |
| `xx build [debug]` | only builds and signs `dist/Clipboard.app` |
| `xx test` | `swift test` |
| `xx package` | release build + `.dmg` and `.zip` in `dist/` |

Without xx: `swift test`, `/bin/bash scripts/build-app.sh`, `open dist/Clipboard.app`.

Only one Clipboard runs at a time (`main.swift`): a second one with the same bundle id shows the Settings of the
running one and quits. `swift run` has no bundle id and is never stopped. To run a build next to the installed
app on purpose: `CLIPBOARD_ALLOW_SECOND=1 dist/Clipboard.app/Contents/MacOS/ClipboardApp`.

## Layout

```
Package.swift               SwiftPM, Swift 5 language mode, two dependencies: GRDB, libwebp
Sources/ClipboardCore/      library without UI, everything here is unit tested
Sources/ClipboardApp/       the app: AppKit for the popup, SwiftUI for Settings and the bars of the popup
Tests/ClipboardCoreTests/   swift-testing (import Testing), not XCTest
Tests/ClipboardAppTests/    the same, for the parts of the app which are plain calculation (no window needed)
Resources/                  Info.plist, AppIcon.icns, icons/ (svg, tracked in ai.md)
scripts/                    build-app.sh, package-app.sh, make-icon.swift
examples/transformers/      sample scripts: trim.sh, uppercase.sh, fail.sh
.github/workflows/          ci.yml, release.yml (release-please)
```

There is no Xcode project. `swift build` produces only an executable; `scripts/build-app.sh` assembles the `.app`
around it (Info.plist, icon, version label) and signs it.

### ClipboardCore

| file | role |
| --- | --- |
| `TypeDetector.swift` | `ClipContent` (mime + bytes). Reads `NSPasteboard`, decides the type, detects the type of script output |
| `Database.swift` | opens the SQLite file, migrations, the SQL function `contains_text` |
| `ItemStore.swift` | the history: add, list, content, delete, markPasted, trim, copyAll. Thread safe |
| `DatabaseFileName.swift` | keeps exactly one extension (`.sqlite`, `.sqlite3`, `.db`) in the name of a new file |
| `MimeRule.swift` | include / exclude glob patterns for MIME types |
| `ScriptRunner.swift` | runs one script: stdin in, stdout out, timeout, limits. Started with `posix_spawn` in its own process group, so the time limit stops its children too |
| `TransformPipeline.swift` | `Transformer` (the config of one script) and the chain of them |
| `SettingsFile.swift` | text of `~/.clipboard/config.yaml`: writes it with comments, reads it back, reports errors with their line |
| `ImageCodec.swift` | `ImageFormat` (avif, jpeg, png, webp), decode, scale, encode |
| `Annotations.swift` | `Annotation` (a shape drawn in the editor), `ShapeRenderer` (draw, flatten into pixels), `CropMath` |
| `ImageDocument.swift` | `ImageDocument` (picture + canvas + shapes, what the editor edits), `FloatingLayer` (a pasted image or lifted selection), `SnapMath` |
| `ImageEffects.swift` | pixelate, blur, spotlight, and `EffectCache` which keeps their results |
| `MarkdownRenderer.swift` | Markdown → styled text for the preview. Parsing is Foundation's `AttributedString(markdown:)`, no library; this adds fonts, indents, bullets, table columns |
| `CpavifToken.swift` | image ⇄ `cpavif_...` text, with limits for decoding |
| `ColorFormats.swift` | `ColorValue` (a picked colour, `#rrggbb`), `ColorFormats.all`: every notation a colour can be pasted in |

### ClipboardApp

| file | role |
| --- | --- |
| `main.swift`, `AppDelegate.swift` | start, menu bar icon, wiring of everything below |
| `AppModel.swift` | `Config` (all settings) and `AppModel` (shared state: config, the settings file, open store, failures) |
| `PasteboardMonitor.swift` | polls the clipboard and saves new content |
| `Paster.swift` | writes to the clipboard and presses ⌘V |
| `Keyboard.swift` | `Shortcut`, `HotKey` (Carbon global shortcut), key names for the current layout |
| `Permissions.swift` | status of permissions and links to System Settings |
| `DatabasePermissionsWindow.swift` | the window shown when the history file was refused because others can read it |
| `Theme.swift` | `Theme` (system / light / dark), `Palette` (colours), `ColorView` |
| `Popup/PopupController.swift` | the history window: list, keys, clicks, search, delete, the paste sequence |
| `Popup/PopupPanel.swift` | the borderless panel which takes keys without activating the app |
| `Popup/PopupBars.swift` | SwiftUI: top bar, failure banner, bottom bar, `IconButtonStyle` |
| `Popup/RowView.swift` | `RowLayout`, `ItemCell` (drawing of a row), thumbnails, selection |
| `Popup/DeleteButton.swift` | the "x" of a row with the "Delete?" confirmation |
| `Popup/PreviewPanel.swift` | full text (tabs: Text / Markdown, the choice is `Config.previewMarkdown`) or large image, beside the popup |
| `Popup/ResizeGrip.swift` | the handle in the bottom right corner |
| `Popup/PasteMenu.swift` | `ImagePasteMode` and the menu asking how to paste an image or a colour (rows are plain texts) |
| `Popup/VersionsButton.swift` | the "▸ 3" button of an image with versions |
| `Editor/EditorModel.swift` | state of the editor: shapes, crop, undo, export settings, background encoding |
| `Editor/CanvasView.swift` | the drawing area: mouse → shapes, moves, crop frame, text field |
| `Editor/ToolPicker.swift` | the tools in the toolbar, each with its key below |
| `Editor/TextHandleView.swift` | a handle of the text which is being written, leaves the keyboard in the text field |
| `Editor/EditorWindow.swift` | the editor window, its toolbar and export controls (SwiftUI), Save |
| `Editor/EditorOptions.swift` | second row of the editor (settings of the tool, shape or area), hints and the list of shortcuts |
| `ScreenColorPicker.swift` | the colour picker: loupe at the mouse, overlay which takes the click, ScreenCaptureKit. Not `ColorPicker`: that name is SwiftUI's, used by the editor |
| `FloatingImage.swift` | a small resizable window with a picture at the mouse, closed with x or Esc; never takes the keyboard |
| `FileWatcher.swift` | reports changes of one file (in-place writes and replaced files), used for the settings file |
| `SelectionWatcher.swift` | experimental: reads the selection of other apps to find a `cpavif_` text |
| `Settings/*.swift` | the Settings window, one view per tab. Own tab bar (a segmented picker), not `TabView`: the window height follows the form of the selected tab, which must end with `.fitsWindow()` to report its height (`SettingsWindow.fit`). Measuring inside the system `TabView` oscillated |

## Data

One table of items (and a small table `tokens`, below), schema in `Database.swift` (migrations `v1`, `v2`, `v3`):

```sql
CREATE TABLE items (
  id INTEGER PRIMARY KEY,
  mime TEXT NOT NULL,            -- text/plain, image/png, image/jpeg, image/webp, image/avif, image/bmp
  text TEXT,                     -- for text/*
  data BLOB,                     -- for image/*, original bytes
  hash TEXT NOT NULL UNIQUE,     -- sha256(mime + 0 + content): one row per content
  byte_size INTEGER NOT NULL,
  width INTEGER, height INTEGER,
  source_app TEXT,               -- bundle id of the frontmost app when copied
  created_at INTEGER NOT NULL,   -- ms
  last_used_at INTEGER NOT NULL, -- ms, copied or pasted
  paste_count INTEGER NOT NULL DEFAULT 0,
  transform_error TEXT,          -- message of a failed on-copy script
  parent_id INTEGER REFERENCES items(id) ON DELETE CASCADE,  -- v2: set for a version of an image
  CHECK ((text IS NULL) <> (data IS NULL))
);
```

Versions (rows with `parent_id`), made by the editor:

- One level only: editing a version saves a sibling. `ItemStore.addVersion` expects a top-level parent.
- `list` returns top-level items with `versionCount`, `versions(of:)` returns the versions, newest first.
- They don't count towards the item limit and are deleted with their image (foreign key cascade).
- Their `hash` includes the id of the parent, so a version may equal another item.
- Saving or pasting a version moves its image to the top of "most recently used".

- Copying content which already exists updates `last_used_at` of its row (moves it to the top).
- Retention: after every add the least recently used rows above `Config.itemLimit` are deleted (0 = unlimited).
- Rollback journal, not WAL, so the history is a single file. File mode `0600`. `secure_delete = ON`.
- A missing file is an error, never silently recreated. A SQLite file of another app is refused.
- A file which the group or other users may open (mode with any of `077`) is refused too, before anything is
  read, and so are the files SQLite keeps next to it (`DatabasePermissions` in `Database.swift`). Checked at
  every opening and at every copy. The app never changes the mode without being asked: it shows
  `DatabasePermissionsWindow` with the files, the `chmod 600` command and a button which runs the same.
- Search uses the SQL function `contains_text` because `LIKE` ignores case only for ASCII.
- **Schema change = a new `registerMigration("v4")`**. Never edit `v1`, `v2` or `v3`: users have files created by them.
- Table `tokens (hash PRIMARY KEY, item_id REFERENCES items ON DELETE CASCADE)`, migration `v3`: which item a
  `cpavif_` text was made from, by the SHA-256 of the AVIF file in the text (`ItemStore.rememberToken`, called
  when an image is pasted as text). A copied `cpavif_` text first goes through `ItemStore.useExisting`: found in
  `tokens`, or an item / version with exactly the same file, means that item moves to the top and nothing is
  added. Needed because a version has another `hash` than the same file as an item, and because an image which
  is not AVIF is converted for its text, so the bytes differ.

Settings are not in the database. They live in two places:

- **`~/.clipboard/config.yaml`** (`SettingsFile` in the core, `AppModel.readSettingsFile` / `writeSettingsFile`):
  database path, item limit, both shortcuts, theme, preview lines, thumbnail size, `PATH` of scripts, the
  experimental selection preview, and all scripts. The app writes it complete after every change, with a comment
  above each key (default, possible values); it reads it at start and after every change of it on disk
  (`FileWatcher`: kernel events of the file and of its folder; setting `watch_config` / `Config.watchSettingsFile`
  switches that off). `AppModel.settingsLog` records every read and write, shown in Settings > General. The file wins
  over `UserDefaults`. A file with an error is never overwritten: `AppModel.settingsError` is shown in Settings
  and in the bottom bar. Environment variable `CLIPBOARD_CONFIG` gives another path (**set it in any test
  harness**, otherwise the real file of the user is written). The YAML reader is own code and knows only
  `key: value` lines and the list of scripts.
- **`UserDefaults`** (domain `com.stopsopa.clipboard`, key `config`): the whole `Config` as one JSON value, so
  also what the windows remember (sizes, sort order, last tab, comparison bar). `Config.load()` merges saved keys
  over the defaults, so a new field with a default value needs no migration.

## Flows

### Copy

`PasteboardMonitor` checks `NSPasteboard.general.changeCount` every 0.3 s (macOS has no "copied" event). On a
change, on the main thread: skip content written by this app (marker type `com.stopsopa.clipboard.own`), skip
confidential content (`org.nspasteboard.ConcealedType` and friends), read with `TypeDetector.read`. Then on a
background queue: `TypeDetector.resolve`, the on-copy scripts, `ItemStore.add`.

Order of types in `TypeDetector.read`, first match wins:

1. file URLs: one supported image file is loaded as an image, anything else becomes paths as text
2. plain text (before images, because apps like Excel put both on the clipboard)
3. image: webp, avif, jpeg, png, bmp kept as they are, TIFF and others converted to PNG

The MIME type of an image comes from its bytes (ImageIO), not from the pasteboard label.

A copied text which is exactly one valid `cpavif_` token is stored as the image it contains
(`TypeDetector.resolve` → `CpavifToken.decode`), and `FloatingImage` shows it at the mouse until it is closed. The system clipboard is
not changed. Spaces and line breaks inside a token are ignored (wrapped lines), but the bytes must be exactly
one AVIF file, so a token inside other text stays text. Base62 (digits and letters only) is used because `-`,
`+` and `/` of base64 end a word in many apps and a double click selected only a piece; the first format
(URL-safe base64) is still read.

### Paste

In `PopupController.paste`: load the content, run the on-paste scripts (background thread), write the result to
the clipboard with the marker type, `markPasted`, hide the panel (or hand the keyboard back when pinned), then
after 80 ms post ⌘V with `CGEvent`. Without the Accessibility permission the item is only copied and the window
says so.

An image is not pasted at once: `PopupController.requestPaste` shows `PasteMenu` (↑ ↓ ↩, 1 2 3, ⎋), which
always starts at the first of `ImagePasteMode`:

| mode | what `Paster.representations` puts on the clipboard |
| --- | --- |
| `image` | the image in its format + PNG |
| `file` | text: the path of `<temporary folder>/Clipboard/image-<id>.<ext>`, written just before (never removed by the app: macOS cleans that folder) |
| `text` | text: `cpavif_...`, always AVIF. An AVIF image is written as it is, other formats are converted at `CpavifToken.conversionQuality` (fixed, not a setting). The item is remembered in table `tokens` |

While the menu is open, `handleKey` gives every key to `handlePasteMenuKey`.

### Colour picker

The eyedropper in the top bar of the popup calls `ScreenColorPicker.start` (an unpinned popup closes first). A
loupe follows the mouse with the pixels under it enlarged and the colour of the middle one; a click takes it,
⎋ or a right click cancels. `AppDelegate.colorPicked` writes `#rrggbb` to the system clipboard (with the own
marker) and saves it with mime `text/x-color` (`ColorValue.mime`), text always `#rrggbb` in sRGB. No schema
change: the type is the `mime` column. As it is `text/*`, search and the "Text Only" filter include it.

- The screen is read only between `start` and `stop`: a loop of `SCScreenshotManager.captureImage` for a square
  of 15 x 15 pixels around the mouse, no stream. Windows of this app are left out of the capture.
- Needs Screen Recording (`Permissions.screenCaptureAllowed`, row in Settings > Permissions, optional). Without
  it the button asks macOS for it and opens that tab.
- A colour row is one block in that colour (`ItemCell.drawContent`, height `RowLayout.colorHeight`). It has no
  preview: the whole row is the paste section (`RowSection`), and Space opens the menu of notations too.
- Pasting a colour shows `PasteMenu` with the notations from `ColorFormats.all` (the first is the default). The
  chosen text keeps the mime `text/x-color` through the on-paste scripts, so their MIME rules can tell it apart.
- **New notation = one entry in `ColorFormats.all`**, nothing else.

### Image editor

A click on the right third of an image row, or E, calls `AppDelegate.openEditor` → `EditorWindowController`. All state is in `EditorModel`:

- `document` (`ImageDocument`) holds the picture, its place (`frame`), the kept area (`canvas`) and `shapes`. All
  coordinates are pixels of the **original** image with the origin top left. The canvas may reach beyond the
  picture, also below zero (transparent there), so neither a crop nor a joined image moves a shape, and undo is
  a plain snapshot of the document.
- `CanvasView` maps view points to image pixels (`toImage`, `toView`) and draws with `ShapeRenderer.draw`, the
  same code `ImageDocument.render` uses for the saved file.
- `selection` is only a border. Moving, resizing or rotating lifts its pixels into `layer` (`FloatingLayer`), a
  pasted image (⌘V) starts as one. ↩ → `placeLayer` (one undo step), ⎋ → `cancelLayer`. Choosing another tool
  places it, Save includes it.
- Painting into the picture (`embed`, `lift`, `clear`, the eraser) first rasterizes the shapes it touches, and the
  ones below those, so the look never changes (`ImageDocument.rasterize`). All other shapes stay objects.
- Effects (redaction, spotlight) read the pixels under them, and replace them (`.copy`): painted over, hidden text
  could shine through. Keep that when changing `ShapeRenderer`.
- During a drag the viewport is `frozen`, otherwise a fitted image would shrink while the canvas grows. Autoscroll
  moves that frozen viewport and repeats the drag with the present place of the mouse. It stops while a third of the
  view still shows the image: without that limit the image is lost and nothing can be dragged back to it.
- Crop: the frame keeps its ratio (`CropMath.drag` with `ratio`), Shift passes `nil`. ↩ applies, ⎋ cancels.
- Every change schedules a background encode (`scheduleEncode`), its result feeds "Result: 38 KB" and the
  part of the canvas right of the comparison bar (`EditorModel.compare`, remembered in `Config.editorCompare`,
  hidden while cropping).
- Save: `EditorModel.export` → `ItemStore.addVersion` → the window closes → the app the user came from is
  activated again → `PopupController.reveal` shows the list with the new version selected.

WebP is not offered: macOS can read it but not write it, it would need libwebp as a dependency.

### Transformers

Config of one script is `Transformer`: label, path, phase (`paste` default, or `copy`), include / exclude MIME
patterns (exclude wins, empty include = all), timeout (5 s), enabled (the switch in the top bar of the popup).

- Order of `Config.transformers` is the order of execution; each script gets the output of the previous one.
- Contract: content on stdin, new content on stdout, message on stderr. Env: `CLIP_MIME`, `CLIP_SOURCE_APP`,
  `CLIP_PHASE`, and `PATH` from `Config.scriptPath`.
- A file with a shebang and the executable bit (or a binary) runs directly, anything else through `/bin/bash`.
- The type is detected again after each step (`TypeDetector.detect`: valid UTF-8 without NUL = text, else image),
  so rules of the next script see the current type.
- Failure = non-zero exit, timeout, missing script, empty or unrecognised output. The chain stops.
  - on paste: nothing is pasted, the clipboard is untouched, the popup shows a banner with "Paste original"
  - on copy: the original is saved with `transform_error`, the row and the menu bar icon show a warning
- On-paste results are never saved. On-copy results replace the content in the database only; the system
  clipboard keeps what was copied.

### Popup keys and mouse

| input | action |
| --- | --- |
| global shortcut | open / close |
| ↑ ↓ | select |
| ↩, or a click on the left third of a row | paste; an image first shows the paste menu |
| Space, or a click on the middle of a row | preview on / off |
| ⇥ while a text is previewed | switch the tab Text / Markdown |
| E, or a click on the right third of an image | open the editor |
| double click outside the left third | paste |
| → ← | show / hide the versions of the selected image |
| ⌫ ⌦ | delete the selected item at once (key repeat ignored); an image with versions needs a second press |
| "x" in a row | first click asks "Delete?", second deletes |
| search shortcut (⌘F) | search on / off, text items only |
| ⎋ | close the preview, then the window |

Pin keeps the window open after a paste and after a click elsewhere. The gear in the bottom left corner opens
Settings (Quit is in its General tab); the version label is next to it.

## Things that are easy to break

- **The popup never activates the app.** `PopupPanel` is a `.nonactivatingPanel` which becomes key, so the app
  the user works in stays frontmost and receives ⌘V. Don't call `NSApp.activate` for the popup, don't turn it
  into a normal window. All keys go through `PopupPanel.onKey` → `PopupController.handleKey`.
- **This app may be the active one when the popup opens.** After Settings or the editor has closed, macOS
  activates nothing in their place, so ⌘V would go to this app and only beep. `PopupController` remembers the
  last other app (`lastOtherApp`) and `finishPaste` activates it and waits for it before ⌘V. Not when a normal
  window of this app had the keyboard when the popup opened (`pasteIntoOwnWindow`): then the paste goes there.
- **The editor is the opposite**: a normal window which activates the app (the text tool needs the keyboard).
  That is why the frontmost app is remembered before it opens and activated again after Save, before the popup
  is shown; otherwise a paste from the list would go nowhere.
- **`Shape` is taken.** The core type is called `Annotation` because `Shape` clashes with SwiftUI in the app.
- **Signing and permissions.** macOS ties Accessibility and "Paste from Other Apps" to the code signature.
  `build-app.sh` signs with the first identity of the keychain so local rebuilds keep the permissions. Released
  builds are ad-hoc signed: permissions have to be granted again after every update (see `RELEASE.md`).
  Everything written into the bundle must happen before `codesign`.
  A release in `/Applications` has the same bundle id as `dist/` but another signature, so the two take the
  permission from each other. `scripts/fix-permissions.sh` (part of `xx run`) signs the installed copy like `dist/`.
  It removes the permission only when it had to sign: never make `xx run` reset it every time.
- **Own content marker.** Every write to the clipboard goes through `Paster.write`, which adds the marker type.
  Without it the monitor would record the app's own pastes (also the transformed ones).
- **Row heights are computed, not measured.** `RowLayout` gives the height from the number of lines or the
  thumbnail size, and `ItemCell` draws to exactly that. Change both together.
- **The list never loads image bytes.** `ItemStore.list` returns `ItemSummary` with the first 4000 characters of
  text; thumbnails are loaded lazily by `ThumbnailLoader`. The cache key contains `createdAt` because SQLite
  reuses ids of deleted rows.
- **Scroll bar.** `OverlayScrollView` forces the overlay style, otherwise the right margin of rows grows by the
  width of the scroll bar.
- **Sections of a row.** `RowSection` decides by the x of the click (`HistoryTable.clickPoint`): paste, preview
  or edit. `ItemCell` draws the sections only under the mouse. The buttons of a row (x, versions) are subviews
  and take their clicks before the table.
- **Click vs double click.** Outside the paste section one click waits up to 0.25 s before it acts, so a double
  click (which pastes) doesn't flash the preview or open the editor. `HistoryTable.onMouseDown` notes what the preview showed before the click.
- **Blocking code off the main thread.** `ScriptRunner.run`, `TypeDetector.resolve` and `Paster.representations`
  block or convert images. UI classes are `@MainActor`.
- **Colours.** Use `Palette` (dynamic colours following the theme), not fixed colours. The theme is applied with
  `NSApp.appearance`; the dark values come from Copy 'Em.
- **Menu bar icon may be invisible on the user's machine**: Bartender hides it. That is why Quit is also in
  Settings > General, which the gear of the popup opens. Don't "fix" it in code.
- **Bash 3.2.** `/bin/bash` of macOS is old; scripts follow the `bash-scripting` skill.

## How to extend

| task | where |
| --- | --- |
| new setting | field with default in `Config` (`AppModel.swift`), key with comment in `SettingsFile` (render, parse, `Config.settingsFile`, `Config.apply`), control in a tab of `Settings/BasicTabs.swift`, react in `AppDelegate.configChanged` or `PopupController.configChanged` if needed |
| new column or table | new migration in `Database.swift`, queries in `ItemStore.swift`, test in `StoreTests.swift` |
| new kind of type filter | case in `TypeFilter` + `WHERE` in `ItemStore.list`; the menu in `TopBar` lists all cases |
| new sort order | case in `SortOrder` + `ORDER BY` in `ItemStore.list`; the menu in `TopBar` lists all cases |
| new clipboard type | `TypeDetector` (`imageTypes`, `read`, `resolve`), `Paster.representations` for writing it back, drawing in `ItemCell` and `PreviewPanel` |
| new key in the popup | `PopupController.handleKey`, the table in `ShortcutsTab` and in `README.md` |
| new button in the popup | `PopupBars.swift` with `IconButtonStyle` |
| new transformer option | field in `Transformer`, use in `TransformPipeline.step`, editor in `TransformersTab.swift`, test in `TransformTests.swift` |
| new permission | check and link in `Permissions.swift`, row in `PermissionsTab` |
| new icon | `stopsopa_icons` skill; svg files go to `Resources/icons`, listed in `ai.md` |
| app icon | change the svg or `scripts/make-icon.swift`, run it, commit `Resources/AppIcon.icns` |
| new editor tool | case in `EditorTool` (symbol, key, label), `Annotation.Kind` with `bounds` and `contains`, drawing in `ShapeRenderer`, `EditorModel.style`, mouse handling in `CanvasView.mouseDown` / `continueDrag`, controls and hint in `EditorOptions.swift` |
| new colour notation | one entry in `ColorFormats.all` (`ColorFormats.swift`); the paste menu lists whatever it returns |
| new output format | case in `ImageFormat` and `ImageCodec.encode`; the picker lists all cases |
| new xx command | `xx.ts`, following the `xx` skill |

Logic which can live without UI goes to `ClipboardCore` with a test.

## Testing

- `swift test`: the store with versions and the upgrade of an old database, type detection, MIME rules, the
  script runner and the pipeline, the image codec, flattening of shapes, crop math, the `cpavif_` token, colour notations.
- Also `swift test`, target `ClipboardAppTests`: texts of shortcuts, `Config.apply`, the sections of a row,
  preview lines and row heights, `ResizeGrip.resize`, `PreviewPanel.area`, and the editor: `EditorTests` sends mouse
  and key events to a `CanvasView` in a window which is never shown.
- The rest of the UI has no automated tests. It was checked by building a throwaway copy of the app whose `main.swift` fills
  a temporary database, drives `PopupController` with synthetic key and mouse events and saves snapshots with
  `cacheDisplay`. If you do that: make the test window unable to take the keyboard (`canBecomeKey` false,
  activation policy `.prohibited`, `alphaValue = 0`), otherwise it steals the user's keystrokes; use a temporary
  database, never the user's; don't touch `dist/` or the running app, the user is using them.
- Not coverable that way, ask the user to try: the real ⌘V into another app, the global shortcut, permissions,
  hover and cursor, the save dialog, the colour picker (loupe, click, Screen Recording), which representation other apps take from a paste with image and text, the
  preview of a selected `cpavif_` text (`SelectionWatcher`).

## Version and release

- `version.txt` is the version, changed only by release-please. Conventional Commits decide the bump.
- `build-app.sh` writes it to `CFBundleShortVersionString`, and `ClipboardVersionLabel` (shown next to the gear):
  `v<version>` when `RELEASE=true` (set only in the release workflow), otherwise the first 5 characters of the
  commit hash, or `dev` outside of git.
- Flow: push to `main` → release-please keeps the pull request "chore(main): release x.y.z" → merging it creates
  the tag and the GitHub release → job `build` attaches `.dmg` and `.zip`. Details in `RELEASE.md`.
- Commit messages are queued with `commits_manager.sh` (see `AGENTS.md`), the user commits.

## Differences from PLAN.md

- One click previews and a double click pastes (the plan: one click pastes).
- Items can be deleted (the plan left deleting out).
- Added later: theme setting, resize handle, version label, app icon, Quit in Settings > General, the preview beside
  the popup.
- Added by `EXTENSION.md`: image editor, versions of images, format and resolution in rows, `cpavif_` text.
- Still left out: quick-paste keys, starred items, filters by app and type, pausing, manual ordering, rich text,
  WebP output, a freehand pen.
