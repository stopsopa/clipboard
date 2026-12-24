# Fixed findings

Findings of `REVIEW.md` which are closed: fixed, or abandoned (marked **Abandoned**, with the
reason). A finding moves here when its fix is in the code; its number stays the one it had in
the review. What is still open stays in `REVIEW.md`.

Many fixes were **not tried in the running app**, only built and covered by tests where a
test can reach them. The list of what to try by hand is in `REVIEW.md`.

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

## 1.4 The delete button skipped its confirmation for assistive tools (low)

Fixed 2026-12-24. Not tried with VoiceOver.

The finding: `DeleteButton.accessibilityPerformPress` deleted at once, the mouse needs two
clicks. An image with versions was lost with one VoiceOver press.

The fix: the press does the same two steps as the mouse: the first one asks, the second one
deletes. The accessibility label follows the state (`describeState`), so the question is
read after the first press ("Delete?" or "Delete with 3 versions?").

## 2.1 Shortcuts in `config.yaml` depended on the keyboard layout

Fixed 2026-12-24. Not tried in the running app.

The finding: a character which no key of the current layout types made the whole settings
file an error. A file written on a US layout could fail after switching the layout.

The fix:

- `Shortcut.parts(of:)` reads the modifiers and the name of the key without asking the
  layout. `Config.apply` keeps the shortcut in use when the key doesn't exist, takes over
  the rest of the file, and returns the names of the shortcuts it skipped.
- `AppModel` writes a line per skipped shortcut to the settings log and shows it as
  `settingsWarning` (orange, Settings > General), not as an error.
- The file keeps its text for such a shortcut (`keptShortcuts`), so a short visit to another
  layout doesn't change the file. Changing the shortcut in Settings writes the new one.
- An unknown modifier or a shortcut without a modifier is still an error.
- Tests: `ConfigTests`, `ShortcutTests`.

## 2.2 Open and search shortcut could be the same

Fixed 2026-12-24. Not tried in the running app.

The finding: nothing stopped the same keys for both. The open shortcut works in every app,
so the window was toggled and the search never got the keys, without any message.

The fix: `ShortcutRecorder` refuses the keys of the other shortcut (`taken`) with a beep,
and `Config.apply` makes a settings file with both equal an error ("open_shortcut and
search_shortcut must differ"). Test: `refusesWhatCanNotWork`.

## 2.3 No retry after a lost database file

Fixed 2026-12-24. Not tried in the running app (needs a disk which is unmounted and back).

The finding: after an unmounted disk the store stayed closed until "Try Again" was clicked,
and copies made meanwhile were lost.

The fix: `AppModel.databaseMissing` notes that the file was gone. At every copy
`reopenMissingDatabase` opens it again when it is back, and that copy is recorded. Only for
a missing file: a foreign file or wrong permissions are not tried again at every copy.

## 2.4 No single instance guard

Fixed 2026-12-24. **Not tried in the running app**, and it changes how the app starts, so try
it first: see the row "one app at a time" in `REVIEW.md`.

The finding: a build from `dist/` and an installed app could run together, both recorded
into the same history file and fought over the global shortcut.

The fix, `quitWhenAlreadyRunning` in `main.swift`, before anything else:

- Another process with the same bundle id is running: this one opens the bundle of the
  running one (which makes it show its Settings, as opening it from Finder does) and quits.
- The other one gets 1.5 seconds to go away first, checked by its process id. `xx run`
  stops the running app and starts the new build right after it; without the wait the new
  build would have found the old one still there and quit, leaving no app at all.
- `swift run` has no bundle id and is never stopped.
- `CLIPBOARD_ALLOW_SECOND` in the environment switches the guard off, to run a build next
  to the installed app on purpose.

What it costs: starting the app while it runs takes up to 1.5 seconds until Settings shows.

## 2.5 Text wins over an image on the pasteboard

**Abandoned** 2026-12-24: tried by the owner of the project and not confirmed, no code was
changed. `osascript -e 'clipboard info'` after copying an image showed pictures only and no
text:

```
JPEG picture, 28442, «class AVIF», 18175, «class 8BPS», 172181, GIF picture, 33867,
«class jp2 », 51612, TIFF picture, 772006, «class PNGf», 106756, «class BMP », 771894,
«class TPIC», 167274
```

So the image is saved as an image. The suspicion and the way to try it stay below, for the
case that an app turns up which does put a text next to a copied image.

`TypeDetector.read` (`Sources/ClipboardCore/TypeDetector.swift`): when a copy has both a text
and a picture, the text is saved and the picture is dropped. That is right for Excel, which
puts a picture of the cells next to their text. The suspicion: some apps put a text (the
address or the name of the image) next to an image copied with "Copy Image", and then the
history gets a line of text where a picture was expected. Not confirmed, no app is known to
do it.

### How to reproduce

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

### Fix, only for apps which were confirmed

In `TypeDetector.read`:

- When the pasteboard has an image type and a text: the image wins if the text is one line
  and is a URL (`URL(string:)` with a scheme) or looks like a file name with an image
  extension. Any other text wins as today, which keeps Excel and Numbers right.
- Test next to `textWinsOverImage` with both cases.

Known cost of that rule: one cell which holds only an address, copied in Excel, would be
saved as the picture of the cell. That is why it is not built before a real app needs it.

## 2.6 No size limit for copied content

Fixed 2026-12-24. Not tried in the running app.

The finding: a text or image of hundreds of MB was stored; only image files had a limit.

The fix: `TypeDetector.maxContentSize` (100 MB) for a text, an image of the pasteboard and
an image file. `TypeDetector.read` returns `RawClip.tooLarge(bytes)` above it, and the
monitor shows "Not saved: the copied content has ..., the limit is ..." in the bottom bar of
the history window (`AppModel.captureNotice`) until the next copy which is saved.
Test: `tooLargeIsNotRead`.

Left as it is: the content is still read once on the main thread, the pasteboard gives no
size before the data. The limit protects the history file.

## 2.7 `ScriptRunner.kill` reached only the script itself

Fixed 2026-12-24.

The finding: a script started with `Process` leads no process group, so a time limit
stopped the script but not what it had started. A background child which kept stdout open
left a thread of the app waiting for as long as it lived.

The fix: `ScriptRunner.spawn` starts the script with `posix_spawn` as the leader of its own
process group (with no open file of the app and default signals). `kill(group:)` sends
SIGTERM, and SIGKILL half a second later, to the whole group. Waiting, the pipes and the
reading of the exit status are done by hand now, the behaviour is the same.
Test: `timeLimitStopsTheChildrenToo`; the older transformer tests pass unchanged.

The smaller alternative of the review (closing the pipes) was dropped: closing a pipe does
not wake a thread which waits in `read` on it.

## 2.8 `CropMath.drag` could go below `minSide`

Fixed 2026-12-24. With a ratio and no room for the smallest frame, the frame now stays as it
was. Test: two cases in `staysInsideAndNotTooSmall`.

## 2.9 `MarkdownRenderer.render` fallback was not cut

Fixed 2026-12-24. The text is cut to `maxLength` once, for the parser and for the fallback.
Test: a case in `plainTextStaysAsItIs`.

## 2.10 `SettingsFile.quoted` did not escape `\r`

Fixed 2026-12-24. A carriage return is written as `\r` and read back, also the pair
`\r\n`, which is one character for Swift. Test: the label in `writesEverythingAndReadsItBack`.

## 2.11 `scripts/test-ci.sh`: `IFS="\n"`

**Abandoned** 2026-12-24: not an error of this project. The `bash-scripting` skill of the
owner prescribes exactly `while IFS="\n" read -r LINE` for iterating over lines, and it
works for the values read here. The script is unchanged.

## 4.1 `ignore_apps`: apps whose copies are never stored

**Abandoned** 2026-12-24, by decision of the owner of the project: it will not be built.
The description stays here, to know what was meant.

What it is: a new setting, a list of bundle ids. A copy made while one of these apps is in
front is not saved to the history.

Why: the app skips a copy today only when the app it comes from marks it as secret, with
one of the markers of nspasteboard.org (`TypeDetector.isConfidential`: `ConcealedType`,
`TransientType`, `AutoGeneratedType`). 1Password sets them, for example. An app which
sets none gets everything it copies stored in the history file, readable there for as long
as the item lives: some password managers, banking apps, a terminal with tokens, a remote
desktop client. The user cannot change those apps, but could name them.

How it would look in `config.yaml`:

```yaml
# Apps whose copies are never saved to the history, by bundle id.
# The bundle id of an app: osascript -e 'id of app "Name of the app"'
# default: []
ignore_apps:
  - com.bitwarden.desktop
  - com.apple.Terminal
```

What it takes:

- `SettingsFile`: a second list next to `transformers` (the parser knows one list of maps,
  a list of plain values is new there), rendering, tests.
- `Config`: `ignoredApps: [String]`, in `settingsFile` and `apply`.
- `PasteboardMonitor.check`: it already reads the bundle id of the frontmost app as
  `source`. One comparison more, before anything is read from the pasteboard.
- Settings: a list in the General tab with add and remove, add offers the running apps.
- The popup could show that a copy was skipped, otherwise a missing item looks like a bug.

Limits, to know before deciding:

- "The app in front" is not always the app which copied: a copy made by a background tool,
  or right while switching apps, is attributed to the wrong one. The same weakness the
  `source_app` column has today.
- It does not protect what was stored before the app was put on the list.


## 4.3 The folder of the settings file is private

Fixed 2026-12-24. `~/.clipboard` is created with mode 0700 (`AppModel.writeSettingsFile`):
the file in it names scripts which the app runs. A folder which exists already keeps its
permissions, the app doesn't change them.

## 4.4 Workflows use actions by commit

Fixed 2026-12-24. `actions/checkout` is pinned to `3d3c42e5` (v7.0.1) and
`googleapis/release-please-action` to `27f1e904` (v5.0.4), both read with `git ls-remote`
on that day. A comment next to each says how to update. Not run: the workflows were not
started after the change.

What it costs: updates of the actions no longer come by themselves.

## 5. Tests of the app target

Fixed 2026-12-24. New test target `ClipboardAppTests` (`Tests/ClipboardAppTests`), which
imports the app itself, so nothing had to move to `ClipboardCore`. 11 tests: texts of
shortcuts, `Config.apply`, sections of a row, preview lines and row heights,
`ResizeGrip.resize`, `PreviewPanel.area`. `Config.load` is not covered: it reads UserDefaults.

## 6. Small things

Fixed 2026-12-24, none tried in the running app:

- `event.keyCode == 53` is `kVK_Escape` now.
- The list of saved types in Settings > Transformers names `text/x-color`.
- `AppModel` has one function which opens the history file (`open(_:create:)`).
- The history file is no longer opened twice at the start.
- `HotKey` removes its event handler and its hot key in `deinit`.
- The key for the editor is the one which types "e" on the layout in use
  (`KeyboardLayout.editKey`), not the physical key of a US keyboard.
