# Fixed findings

Findings of `REVIEW.md` which are fixed. A finding moves here when its fix is in the code;
its number stays the one it had in the review. What is still open stays in `REVIEW.md`.

## 1.1 Crash: a huge or infinite script timeout (high)

Fixed 2026-12-24.

The finding:

- `Sources/ClipboardCore/SettingsFile.swift` rendered the timeout with
  `String(Int(script.timeout))` whenever the value had no fraction.
- The parser accepted any `Double` above 0, so `timeout: inf`, `timeout: 1e19` or
  `timeout: 1e400` passed. `Int(...)` of such a value traps.
- The app writes the file right after reading it (`AppModel.readSettingsFile`), so the crash
  came at once, and again at every start until the file was fixed by hand: a crash loop.
- The same value could be typed in Settings > Transformers > "Timeout in seconds", which
  only rejected values `<= 0`.
- Side effect: with `inf` the JSON encoder fails and `Config.save()` drops the error
  silently, so nothing was saved to UserDefaults either.

The fix:

- `SettingsFile.maxTimeout` = 3600 s. The parser refuses everything which is not above 0 and
  at most that, with the line of the error.
- `SettingsFile.validTimeout` turns any value into a usable one. The rendering uses it, so a
  value saved before the limit existed cannot trap, and the field in Settings uses it too.
- Tests: `saysWhatIsWrongAndWhere` (refused values) and `writesATimeoutWhichIsNoUsableNumber`.

Checked: build and the settings tests pass.

## 1.2 Esc in the text tool of the editor probably closes the window (medium)

Fixed 2026-12-24. **Not tried in the running app**, neither the bug nor the fix: both come
from reading the code. To try: editor, text tool, type, Esc. Expected: the text is dropped,
the window stays open.

The finding: `EditorWindow.swift` turns every `cancelOperation` into `performClose`. While
the text field of the canvas has the keyboard, Esc is not handled by `CanvasView.keyDown`
but travels up to the window, which then asks "Close without saving?" or closes the editor.

The fix: `CanvasView.control(_:textView:doCommandBy:)` takes Esc of the text field itself
and gives up what was typed: a new text is not added, an edited one stays as it was.

Checked: build passes.

## 1.3 Unbalanced `NSCursor.pop()` in the colour picker (low)

Fixed 2026-12-24.

The finding: `ScreenColorPicker.stop()` popped the cursor every time, but the push happens
only in `showOverlays()`. When `SCShareableContent` fails, `stop()` runs before any push.

The fix: `cursorPushed` remembers the push, `stop()` pops only then.

Checked: build passes.

## 1.5 The limit field in Settings can show an old value (low)

Fixed 2026-12-24. Not tried in the running app.

The finding: in `GeneralTab` (`BasicTabs.swift`) `limit` was copied from the config only in
`onAppear`. A change of `max_items` in `config.yaml` while the tab was open left the old
number in the field, and "Apply" would have written it back.

The fix: `.onChange(of: model.config.itemLimit) { _, new in limit = new }` next to the
`.onAppear`. It also replaces a number which is typed but not applied yet, when the file
changes at that moment: the file wins everywhere else too.

Checked: build passes.

## 3. Performance (all five findings)

Fixed 2026-12-24. **Not tried in the running app**: the build and the tests pass, but the
behaviour of the list, the search and the editor on screen was not looked at. To try, with a
history above 500 items: scroll to the end of the list (it must grow), type in the search
field, delete an item far down, open versions far down, save a large image in the editor.

### 3.1 `ItemStore.list` had no limit

The finding: every opening of the popup loaded every row with up to 4000 characters, and
the table asked for the height of each.

The fix:

- `ItemStore.list` has a `limit` parameter (nil = all) and `ItemStore.count(search:type:)`
  gives the number of all items for the same search and kinds.
- `PopupController` reads the history in pieces of `pageSize` = 500 top-level items. The
  first piece when the window opens, the next one when the list is scrolled close to its
  end (`scrolled`, `loadMore`), keeping the selection and the place of the scrolling.
- Going back to the top of the list (opening, a new search, another sort order) goes back
  to the first piece.
- The number in the bottom bar is still the number of all items, not of the shown ones.
- Test: `limitGivesTheFirstItemsAndCountAllOfThem`.

What changes for the user: nothing with up to 500 items. Above that, the list grows while
scrolling. The keys ↓ and ↑ reach the rest the same way, as the selection scrolls the list.

### 3.2 Search ran on the main thread at every keystroke

The finding: a full scan with a Swift function over the complete text of every item, at
every key, on the main thread.

The fix: `searchSoon` waits 150 ms after the last key, `search` then reads the database off
the main thread. `listGeneration` changes with every reading of the list, so a result which
arrives after a newer reading has started is dropped. FTS5 was not needed for this.

### 3.3 Preview and editor save worked on the main thread

The finding: `PopupController.showPreview` loaded a whole image out of the database, and
`EditorModel.export` encoded it, both on the main thread.

The fix:

- `showPreview` reads the content off the main thread. `previewRequest` changes with every
  preview asked for or closed (`closePreview`), so content which arrives late is dropped.
- `EditorModel.export(_:)` encodes off the main thread and hands the result to a closure.
  While it runs, `saving` disables the Save button and shows a spinner. A window closed
  meanwhile saves nothing.

### 3.4 Typing in Settings wrote `config.yaml` at every keystroke

The fix: `AppModel.writeSettingsFileSoon` writes 0.5 s after the last change.
`flushSettingsFile`, called from `applicationWillTerminate`, writes a change which still
waits when the app quits: the file wins over the saved settings at the next start, so a
change which never reached it would be lost. UserDefaults is still written at once.

Left as it is: an app which is killed or crashes within that half second loses the last
change of the settings.

### 3.5 The plain text preview had no length limit

The fix: `PreviewPanel.plain` cuts the text of the "Text" tab at `MarkdownRenderer.maxLength`
(300 000), with a last line which says that the text is longer. Pasting gives the whole text.

Checked for all five: build passes, 51 tests pass.

## 4.2 The permissions of the history file are enforced

Added 2026-12-24, asked for after the review (section 4 only said that the file is created
with mode 0600). **Not tried in the running app**: the check itself is covered by tests, the
window was not looked at. To try: `chmod 644` on the history file, then start the app, or
copy something while it runs; the window must appear, "Fix Permissions" must close it and
the history must be back.

What was missing: the app created its file with 600, but opened any file whatever its mode:
one restored from a backup, made by another tool, or changed by hand.

What it does now:

- `DatabasePermissions` (`Sources/ClipboardCore/Database.swift`): `check` throws
  `StoreError.unsafePermissions` when the history file, or a file SQLite keeps next to it
  (`-journal`, `-wal`, `-shm`), may be read, written or run by the group or by others (any
  bit of `077`). `Database.open` asks it before anything is read, so such a file is not
  opened at all.
- The same check runs at every copy (`PasteboardMonitor.check`), for a mode changed while
  the app runs. The store is closed then.
- The app never changes the mode without being asked. `DatabasePermissionsWindow` shows the
  files with their modes, the `chmod 600 ...` command with a copy button, "Fix Permissions"
  (runs the same), "Check Again" (after a fix in a terminal) and "Open Settings".
- `AppModel.permissionProblem` holds the refused file. It is set at the start, when another
  file is chosen in Settings, and at a copy; the window follows it and closes by itself when
  the file was opened.
- Tests: `DatabasePermissionsTests` (refused and accepted modes, the journal, the fix, the
  quoting of the command).

Limits:

- A volume without permissions (exFAT, most network shares) reports one mode for every file
  and ignores `chmod`: a history file there is always refused. The window says so and names
  the way out (a file on the disk of the Mac).
- Only the mode is checked, not the owner and not the folders above the file.
- The settings file `~/.clipboard/config.yaml` is not checked.

Checked: build passes, 54 tests pass.
