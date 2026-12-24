# Project review

Date: 2026-12-24. Scope: every file in `Sources/` (including the uncommitted colour picker),
`Package.swift`, `scripts/*.sh`, `.github/workflows/*.yml`. Tests were only skimmed by name.
Docs, `xx.ts`, `dist/` and `__linked/` were not read.

Nothing was compiled or run for this review: every finding comes from reading the code.
Items marked **verify** are suspicions which need a run of the app to confirm.

Overall: the code is in good shape. Clear split between `ClipboardCore` (pure, tested) and
`ClipboardApp` (AppKit), careful threading, good comments which explain the why. One real
crash was found, the rest are edge cases, performance limits and small inconsistencies.

## 1. Bugs

### 1.1 Crash: a huge or infinite script timeout (high)

**Fixed**: limit of 3600 s (`SettingsFile.maxTimeout`) in the parser and in the text field,
and `SettingsFile.validTimeout` makes the rendering safe for values saved before the limit.

- `Sources/ClipboardCore/SettingsFile.swift:152` renders the timeout with
  `String(Int(script.timeout))` whenever the value has no fraction.
- `SettingsFile.swift:262` accepts any `Double` above 0, so `timeout: inf`, `timeout: 1e19`
  or `timeout: 1e400` pass the parser. `Int(...)` of such a value traps.
- The app writes the file right after reading it (`AppModel.swift:179`), so the crash comes
  at once, and again at every start until the file is fixed by hand: a crash loop.
- The same value can be typed in Settings > Transformers > "Timeout in seconds"
  (`TransformersTab.swift:100` only rejects values `<= 0`).
- Side effect: with `inf` the JSON encoder fails and `Config.save()` (`AppModel.swift:94`)
  drops the error silently, so nothing is saved to UserDefaults either.

Fix: one upper limit (for example 3600 s) and `isFinite` in the parser and in the text field,
and a rendering which cannot trap.

### 1.2 Esc in the text tool of the editor probably closes the window (medium, verify)

**Fixed in code, not tried in the running app**: `CanvasView` takes Esc of the text field
itself (`control(_:textView:doCommandBy:)`) and gives up the typed text.

`EditorWindow.swift:11` turns every `cancelOperation` into `performClose`. While the text
field of the canvas (`CanvasView.swift:337`) has the keyboard, Esc is not handled by
`CanvasView.keyDown` but travels up to the window. Expected: Esc ends the text. Suspected:
it asks "Close without saving?" or closes the editor.

### 1.3 Unbalanced `NSCursor.pop()` in the colour picker (low)

**Fixed**: `cursorPushed` remembers the push, `stop()` pops only then.

`ScreenColorPicker.swift:87` pops in every `stop()`, but the push happens only in
`showOverlays()` (`:101`). When `SCShareableContent` fails, `stop()` runs before any push.
Fix: remember whether the cursor was pushed.

### 1.4 The delete button skips its confirmation for assistive tools (low)

`DeleteButton.swift:69`: `accessibilityPerformPress` deletes at once, the mouse needs two
clicks. An image with versions is lost with one VoiceOver press.

Fix (not applied), about 6 lines in `DeleteButton.swift`:

- `accessibilityPerformPress` does what `mouseUp` does: the first press sets
  `state = .confirming`, the second one calls `onDelete`.
- The accessibility label follows the state, so VoiceOver reads the question after the first
  press ("Delete?" or "Delete with 3 versions?") and "Delete" again after `reset()`.
- `mouseExited` never comes for VoiceOver, so the state would stay at the question. The
  `reset()` in `ItemCell.configure` already covers the reuse of the row.

### 1.5 The limit field in Settings can show an old value (low)

`BasicTabs.swift:61,153`: `limit` is copied from the config only in `onAppear`. A change of
`max_items` in `config.yaml` while the tab is open leaves the old number in the field, and
"Apply" would write it back.

Fix (not applied), one line in `GeneralTab` next to the existing `.onAppear`:

```swift
.onChange(of: model.config.itemLimit) { _, new in limit = new }
```

It also replaces a number which is typed but not applied yet, when the file changes at that
moment. Acceptable: the file wins everywhere else too.

## 2. Robustness and edge cases

- **Shortcuts in `config.yaml` depend on the keyboard layout** (`Keyboard.swift:51,113`).
  A character which no key of the current layout types makes `Shortcut(text:)` return nil,
  and then the whole file is rejected (`AppModel.swift:54`). A file written on a US layout
  can fail after switching the layout. Idea: reject only that one key and keep the old
  shortcut, with a line in the settings log.
- **Open and search shortcut may be the same**: nothing checks it (`BasicTabs.swift:232`).
- **No retry after a lost database file** (`PasteboardMonitor.swift:36`): after an unmounted
  disk the store stays nil until "Try Again" is clicked, and copies made meanwhile are lost
  without a second warning. Idea: try to open again at every clipboard change.
- **No single instance guard**: a build from `dist/` and an installed app can run together,
  both record into the same file and fight over the hot key.
- **Text wins over an image on the pasteboard** (`TypeDetector.swift:72`). Right for Excel,
  as the comment says, but **verify** "Copy Image" in Safari and Figma: when they also put a
  URL or a name as text, the image is stored as text.
- **No size limit for copied content**: a text or image of hundreds of MB is read on the
  main thread (`PasteboardMonitor.swift:33`) and stored. Images from files have a limit
  (100 MB), the pasteboard has none.
- **`ScriptRunner.kill`** (`ScriptRunner.swift:117`): a child started by `Process` is not a
  process group leader, so only the script itself gets the signal. A background child which
  keeps stdout open leaves one reader thread blocked for as long as it lives.
- **`CropMath.drag`** (`Annotations.swift:233`): after the `fit` scaling with a ratio, a side
  can get smaller than `minSide`.
- **`MarkdownRenderer.render`** (`MarkdownRenderer.swift:19`): the fallback returns the whole
  text, not the text cut to `maxLength`.
- **`SettingsFile.quoted`** (`SettingsFile.swift:362`) does not escape `\r`; a label with a
  carriage return does not survive a round trip.
- **`scripts/test-ci.sh:40,65`**: `IFS="\n"` sets the separators to the two characters `\`
  and `n`, not to a line break. Harmless for process ids, but not what it says. `IFS=` is
  enough.

## 3. Performance

Fine for the default limit of 1000 items. With `max_items: 0` (unlimited) these grow without
bound:

- `ItemStore.list` (`ItemStore.swift:115`) has no `LIMIT`: every opening of the popup loads
  every row with up to 4000 characters, and the table asks for the height of each
  (`RowView.swift:40` splits the text again per row).
- Search (`PopupController.swift:644`) runs on the main thread at every keystroke, as a full
  scan with a Swift function over the complete text of every item (`Database.swift:55`).
  Ideas: a short debounce, the query off the main thread, or FTS5.
- `PopupController.showPreview` (`:359`) and `EditorModel.export` (`EditorModel.swift:212`)
  load or encode a whole image on the main thread. Noticeable with large screenshots in AVIF.
- Typing in Settings > Transformers writes UserDefaults and `config.yaml` at every keystroke
  (`AppModel.swift:102`). Cheap, but a debounce would save disk writes and log lines.
- The plain text preview has no length limit (`PreviewPanel.swift:67`), the Markdown one has.

## 4. Security and privacy

Good already: the history file is created with mode 0600, `secure_delete` is on, the
nspasteboard.org markers of password managers are respected, temporary files are 0600 in a
0700 folder, a foreign SQLite file is refused.

Possible additions:

- A list of apps whose copies are never stored (by bundle id), for tools which set no marker.
- `config.yaml` names scripts which the app runs, and is taken over while the app runs. Its
  folder is created with the default mode; 0700 for `~/.clipboard` would cost nothing.
- Workflows use actions by tag (`actions/checkout@v7`, `release-please-action@v5`), and
  `release.yml` has `contents: write`. Pinning to commit hashes closes that door.

## 5. Tests

- `ClipboardCore` is covered well (store, settings, images, tokens, transformers, colours).
- `ClipboardApp` has no tests. Pure pieces which would be cheap to test:
  `Shortcut.text` / `Shortcut(text:)`, `RowSection.at` / `span`, `ResizeGrip.resize`,
  `PreviewPanel.area`, `RowLayout.previewLines`, `Config.load` (merge of missing keys).
  They would need a move into `ClipboardCore` or a test target for the app.
- Missing case in the settings tests: the timeout limits of 1.1.

## 6. Small things

- `BasicTabs.swift:278`: `event.keyCode == 53`, elsewhere it is `kVK_Escape`.
- `TransformersTab.swift:111`: the list of saved types lacks the new `text/x-color`.
- `AppModel.openDatabase()` and `openDatabase(at:)` (`AppModel.swift:224,250`) are the same
  but for the `create` rule; one function with a parameter would do.
- At start the database can be opened twice: once from `readSettingsFile` in `init` when the
  path in the file differs, then again from `applicationDidFinishLaunching`.
- `HotKey` (`Keyboard.swift:156`) never removes its Carbon event handler. No problem while
  there is exactly one for the life of the app, worth a `deinit` if that changes.
- The `E` key for the editor (`PopupController.swift:351`) is the physical key, so on Dvorak
  it is another letter. `KeyboardLayout` could translate it as it does for ⌘V.

## Fix plan

In the order to do it. Done so far: 1.1, 1.2 (not tried in the running app), 1.3.
Everything below is a plan, none of it is applied.

### Step 1: try in the running app, then decide

| What | How to try | Fix when confirmed |
| --- | --- | --- |
| 1.2 Esc in the text tool | editor, text tool, type, Esc | already in the code; expected: the text is dropped, the window stays |
| "Copy Image" in Safari and Figma | copy an image in each, look at the new item | `TypeDetector.read`: the image wins when the text is a single URL or file name |

### Step 2: small bugs, a few lines each

| What | Fix |
| --- | --- |
| 1.4 delete for VoiceOver | see 1.4 |
| 1.5 limit field | see 1.5 |
| same open and search shortcut | refuse in `ShortcutRecorder` and in `Config.apply`, with a message |
| `MarkdownRenderer` fallback | return the cut text, not the whole one |
| `SettingsFile.quoted` | escape `\r`, read it back in `scalar`, add a test |
| `CropMath.drag` | keep `minSide` after the `fit` scaling, add a test |
| `scripts/test-ci.sh` | `IFS=` instead of `IFS="\n"` |
| `event.keyCode == 53` | `kVK_Escape` |
| list of saved types in Transformers | add `text/x-color` |
| two `openDatabase` functions | one function with a `create` parameter |
| database opened twice at start | skip the second opening when the store is open for that path |
| `E` key on other layouts | translate through `KeyboardLayout`, as for ⌘V |

### Step 3: robustness

| What | Fix |
| --- | --- |
| shortcuts depend on the layout | an unknown key in `config.yaml` keeps the old shortcut and writes a line to the settings log, the rest of the file is taken over |
| lost database file | `PasteboardMonitor.check`: when the store is nil and the file exists again, call `openDatabase()` |
| two instances | at start: another process with the same bundle id is running, activate it and quit |
| size of copied content | skip pasteboard content above a limit (text and image), the same 100 MB as for files |
| `ScriptRunner.kill` | start the script in its own process group, so its children get the signal too |

### Step 4: performance (matters only with unlimited history)

| What | Fix |
| --- | --- |
| search at every keystroke | 150 ms debounce, the query off the main thread, late results dropped |
| `ItemStore.list` without limit | `LIMIT`, more rows loaded on scrolling |
| preview and editor export | load and encode off the main thread |
| typing in Settings > Transformers | debounce the writing of `config.yaml` |
| plain text preview | the same cut of the length as for Markdown |

### Step 5: security

| What | Fix |
| --- | --- |
| `~/.clipboard` | create with mode 0700 |
| workflows | pin the actions to commit hashes |
| apps which set no marker | new setting `ignore_apps` (bundle ids), a feature of its own |

### Step 6: tests

Move the pure parts (`Shortcut` text, `RowSection`, `ResizeGrip.resize`, `PreviewPanel.area`,
`RowLayout.previewLines`) to where the tests reach them, and add tests.

### Decisions needed before the code

- Single instance guard: changes how a build from `dist/` runs beside the installed app.
- `LIMIT` with loading on scroll: changes how the list behaves.
- `ignore_apps`: a new feature.
- The rule "image wins" of step 1, after it was tried.
