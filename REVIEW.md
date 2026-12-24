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

Fixed findings are moved to `FIXED.md` and keep their number: 1.1, 1.2 and 1.3 are there.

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

## 2. Robustness and edge cases

None of the fixes below is applied. Each one says where the change goes and what it costs.

### 2.1 Shortcuts in `config.yaml` depend on the keyboard layout

`Keyboard.swift:51,113`: a character which no key of the current layout types makes
`Shortcut(text:)` return nil, and then the whole file is rejected (`Config.apply` in
`AppModel.swift`). A file written on a US layout can fail after switching the layout.

Fix, in `Config.apply`:

- An unusable `open_shortcut` or `search_shortcut` no longer throws. The shortcut of the
  running app stays, and `apply` returns the names of the keys it skipped.
- `AppModel.readSettingsFile` writes one line per skipped key to the settings log
  ("open_shortcut "cmd+`": no such key on this keyboard layout, kept ⌘§") and shows it as
  `shortcutWarning`, not as `settingsError`, so the rest of the file is taken over and the
  file is still written.
- The file is not rewritten with the kept shortcut while the warning is there, otherwise a
  short visit to another layout would change the file for good.

Cost: about 20 lines. `Config.apply` is in the app target, so no test without step 6.

### 2.2 Open and search shortcut may be the same

`BasicTabs.swift`: nothing checks it. The open shortcut is global, so the search one would
never arrive.

Fix:

- `ShortcutRecorder` gets the other shortcut as `taken`. A pressed combination which equals
  it is refused with a beep, as an unusable one is now.
- `Config.apply` throws "open_shortcut and search_shortcut must differ" for the file.

Cost: about 10 lines.

### 2.3 No retry after a lost database file

`PasteboardMonitor.swift:36`: after an unmounted disk the store stays nil until "Try Again"
is clicked, and copies made meanwhile are lost without a second warning.

Fix, in `PasteboardMonitor.check`, before the `guard let store`:

- When `model.store == nil`, `model.databaseError != nil` and the file exists again:
  call `model.openDatabase()`. The copy which triggered it is then recorded as usual.
- Not tried more often than the clipboard changes, so it costs one `fileExists` per copy.

Cost: about 5 lines. A file which exists but stays broken (foreign database) is opened again
at every copy; cheap, and the error text stays the same.

### 2.4 No single instance guard

A build from `dist/` and an installed app can run together, both record into the same file
and fight over the hot key.

Fix, first lines of `main.swift`:

- `NSRunningApplication.runningApplications(withBundleIdentifier:)` for the own bundle id,
  without the own process. When one is found: `activate()` it (it shows Settings through
  `applicationShouldHandleReopen`) and `exit(0)`.
- `swift run` has no bundle id, so a development run is never stopped by this.

Cost: about 8 lines. **Decision**: a signed build from `dist/` has the same bundle id as the
installed app, so the two could no longer run side by side. An environment variable
(`CLIPBOARD_ALLOW_SECOND=1`) would keep that possible.

### 2.5 Text wins over an image on the pasteboard (verify)

`TypeDetector.swift:72`. Right for Excel, as the comment says. To try: "Copy Image" in
Safari and in Figma. When they also put a URL or a name as text, the image is stored as text.

Fix, only when confirmed, in `TypeDetector.read`:

- When the pasteboard has an image type and a text: the image wins if the text is one line
  and is a URL (`URL(string:)` with a scheme) or looks like a file name with an image
  extension. Any other text wins as today, which keeps Excel and Numbers right.
- Test next to `textWinsOverImage` with both cases.

Cost: about 15 lines and a test.

### 2.6 No size limit for copied content

A text or image of hundreds of MB is read on the main thread (`PasteboardMonitor.swift:33`)
and stored. Images from files have a limit (100 MB), the pasteboard has none.

Fix:

- `TypeDetector.read` gets `maxBytes` (default: the existing `maxImageFileSize`, renamed to
  `maxContentSize`). Text: skipped when `text.utf8.count` is above it. Image: skipped when
  `data.count` is above it.
- A skipped copy is not silent: `read` returns a new case `RawClip.tooLarge(bytes)`, and the
  monitor shows "Not saved: 312 MB is above the limit of 100 MB" as notice of the popup.

Cost: about 20 lines and a test. The read itself stays on the main thread: the pasteboard
gives no size before the data, so the limit protects the database, not the one read.

### 2.7 `ScriptRunner.kill` reaches only the script itself

`ScriptRunner.swift:117`: a child started by `Process` is not a process group leader, so the
test `getpgid(pid) == pid` is never true and only the script gets the signal. A background
child which keeps stdout open leaves one reader thread blocked for as long as it lives.

Fix:

- Start the script with `posix_spawn` and `POSIX_SPAWN_SETPGROUP` instead of `Process`, so
  it leads its own group and `kill(-pid, ...)` reaches its children. `Process` has no option
  for it.
- Smaller alternative, which keeps `Process`: after the time limit close the reading ends of
  the pipes from the main thread of `run`, which ends the reader threads whatever the
  children do. The children stay alive, but nothing of the app waits for them.

Cost: the alternative is about 6 lines, the full fix about 60 with the pipe handling. The
alternative is enough for the problem named here.

### 2.8 `CropMath.drag` can go below `minSide`

`Annotations.swift:233`: after the `fit` scaling with a ratio, a side can get smaller than
`minSide`.

Fix: after `fit`, when `min(width, height) < minSide`, return `rect` unchanged (the drag is
refused at that point, the frame stays as it was). Scaling up again would leave the bounds.

Cost: 2 lines and one case in `staysInsideAndNotTooSmall`.

### 2.9 `MarkdownRenderer.render` fallback is not cut

`MarkdownRenderer.swift:19`: the fallback returns the whole text, not the text cut to
`maxLength`.

Fix: take `String(source.prefix(maxLength))` once at the top and use it for the parser and
for the fallback.

Cost: 2 lines.

### 2.10 `SettingsFile.quoted` does not escape `\r`

`SettingsFile.swift`: a label with a carriage return does not survive a round trip, and the
line reader cuts a `\r` at the end of a line.

Fix: `quoted` writes `\r` as the two characters `\` `r`, `scalar` reads `r` after a
backslash back. One case in `writesEverythingAndReadsItBack`.

Cost: 2 lines and the test.

### 2.11 `scripts/test-ci.sh`: `IFS="\n"`

Lines 40 and 65: it sets the separators to the two characters `\` and `n`, not to a line
break. Harmless for process ids, but not what it says.

Fix: `IFS=` in both places, which is the usual form for reading whole lines.

Cost: 2 words.

## 3. Performance

Fixed, see `FIXED.md`.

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

In the order to do it. Everything below is a plan, none of it is applied. A finding which
gets fixed leaves this file, with its row here, and goes to `FIXED.md`.

### Step 1: try in the running app, then decide

| What | How to try | Fix when confirmed |
| --- | --- | --- |
| 1.2 Esc in the text tool (fix is in the code, see `FIXED.md`) | editor, text tool, type, Esc | nothing more when the text is dropped and the window stays |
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
