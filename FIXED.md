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
