# Context for AI sessions

What this app is, how the code is laid out, and how to change it without breaking the parts that are easy to
break. Read this before touching the code. Rules for working in the repository (style, commits, allowed commands)
are in `AGENTS.md`, user-facing usage is in `README.md`, releasing is in `RELEASE.md`.

`PLAN.md` is the original plan and is partly outdated (see "Differences from PLAN.md" at the end). This file wins.

## What the app does

Clipboard is a multi-clipboard for macOS, a replacement for Copy 'Em:

- records every copied text and image into one SQLite file, chosen by the user in Settings
- a global shortcut (default ⌘`) opens the history in a floating window at the mouse
- the user picks an item and the app pastes it into the app they were working in
- user-defined scripts ("transformers") can change the content when pasting or when copying
- menu bar app without a Dock icon (`LSUIElement`), not sandboxed, not for the App Store

Requires macOS 15.4+ (first version with `NSPasteboard.accessBehavior`), Apple silicon.

## Commands

`xx.ts` is the menu of commands of the project (see the `xx` skill for how to call it without a terminal):

| command | what it does |
| --- | --- |
| `xx run` | release build, then replaces the running app. For everyday use |
| `xx dev` | debug build attached to the terminal, ctrl+c quits the app |
| `xx stop` | quits the app |
| `xx build [debug]` | only builds and signs `dist/Clipboard.app` |
| `xx test` | `swift test` |
| `xx package` | release build + `.dmg` and `.zip` in `dist/` |

Without xx: `swift test`, `/bin/bash scripts/build-app.sh`, `open dist/Clipboard.app`.

## Layout

```
Package.swift               SwiftPM, Swift 5 language mode, one dependency: GRDB
Sources/ClipboardCore/      library without UI, everything here is unit tested
Sources/ClipboardApp/       the app: AppKit for the popup, SwiftUI for Settings and the bars of the popup
Tests/ClipboardCoreTests/   swift-testing (import Testing), not XCTest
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
| `ScriptRunner.swift` | runs one script: stdin in, stdout out, timeout, limits |
| `TransformPipeline.swift` | `Transformer` (the config of one script) and the chain of them |

### ClipboardApp

| file | role |
| --- | --- |
| `main.swift`, `AppDelegate.swift` | start, menu bar icon, wiring of everything below |
| `AppModel.swift` | `Config` (all settings) and `AppModel` (shared state: config, open store, failures) |
| `PasteboardMonitor.swift` | polls the clipboard and saves new content |
| `Paster.swift` | writes to the clipboard and presses ⌘V |
| `Keyboard.swift` | `Shortcut`, `HotKey` (Carbon global shortcut), key names for the current layout |
| `Permissions.swift` | status of permissions and links to System Settings |
| `Theme.swift` | `Theme` (system / light / dark), `Palette` (colours), `ColorView` |
| `Popup/PopupController.swift` | the history window: list, keys, clicks, search, delete, the paste sequence |
| `Popup/PopupPanel.swift` | the borderless panel which takes keys without activating the app |
| `Popup/PopupBars.swift` | SwiftUI: top bar, failure banner, bottom bar, `IconButtonStyle` |
| `Popup/RowView.swift` | `RowLayout`, `ItemCell` (drawing of a row), thumbnails, selection |
| `Popup/DeleteButton.swift` | the "x" of a row with the "Delete?" confirmation |
| `Popup/PreviewPanel.swift` | full text or large image, beside the popup |
| `Popup/ResizeGrip.swift` | the handle in the bottom right corner |
| `Settings/*.swift` | the Settings window, one view per tab |

## Data

One table, schema in `Database.swift` (migration `v1`):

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
  CHECK ((text IS NULL) <> (data IS NULL))
);
```

- Copying content which already exists updates `last_used_at` of its row (moves it to the top).
- Retention: after every add the least recently used rows above `Config.itemLimit` are deleted (0 = unlimited).
- Rollback journal, not WAL, so the history is a single file. File mode `0600`. `secure_delete = ON`.
- A missing file is an error, never silently recreated. A SQLite file of another app is refused.
- Search uses the SQL function `contains_text` because `LIKE` ignores case only for ASCII.
- **Schema change = a new `registerMigration("v2")`**. Never edit `v1`: users have files created by it.

Settings are not in the database: `Config` is stored as one JSON value in `UserDefaults` (domain
`com.stopsopa.clipboard`, key `config`). `Config.load()` merges saved keys over the defaults, so a new field with
a default value needs no migration.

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

### Paste

In `PopupController.paste`: load the content, run the on-paste scripts (background thread), write the result to
the clipboard with the marker type, `markPasted`, hide the panel (or hand the keyboard back when pinned), then
after 80 ms post ⌘V with `CGEvent`. Without the Accessibility permission the item is only copied and the window
says so.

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
| ↩ or double click | paste |
| Space or one click | preview on / off |
| ⌫ ⌦ | delete the selected item at once (key repeat ignored) |
| "x" in a row | first click asks "Delete?", second deletes |
| search shortcut (⌘F) | search on / off, text items only |
| ⎋ | close the preview, then the window |

Pin keeps the window open after a paste and after a click elsewhere. The gear in the bottom left corner has
Settings and Quit; the version label is next to it.

## Things that are easy to break

- **The popup never activates the app.** `PopupPanel` is a `.nonactivatingPanel` which becomes key, so the app
  the user works in stays frontmost and receives ⌘V. Don't call `NSApp.activate` for the popup, don't turn it
  into a normal window. All keys go through `PopupPanel.onKey` → `PopupController.handleKey`.
- **Signing and permissions.** macOS ties Accessibility and "Paste from Other Apps" to the code signature.
  `build-app.sh` signs with the first identity of the keychain so local rebuilds keep the permissions. Released
  builds are ad-hoc signed: permissions have to be granted again after every update (see `RELEASE.md`).
  Everything written into the bundle must happen before `codesign`.
- **Own content marker.** Every write to the clipboard goes through `Paster.write`, which adds the marker type.
  Without it the monitor would record the app's own pastes (also the transformed ones).
- **Row heights are computed, not measured.** `RowLayout` gives the height from the number of lines or the
  thumbnail size, and `ItemCell` draws to exactly that. Change both together.
- **The list never loads image bytes.** `ItemStore.list` returns `ItemSummary` with the first 4000 characters of
  text; thumbnails are loaded lazily by `ThumbnailLoader`. The cache key contains `createdAt` because SQLite
  reuses ids of deleted rows.
- **Scroll bar.** `OverlayScrollView` forces the overlay style, otherwise the right margin of rows grows by the
  width of the scroll bar.
- **Click vs double click.** One click waits up to 0.25 s before showing the preview, so a double click doesn't
  flash it. `HistoryTable.onMouseDown` notes what the preview showed before the click.
- **Blocking code off the main thread.** `ScriptRunner.run`, `TypeDetector.resolve` and `Paster.representations`
  block or convert images. UI classes are `@MainActor`.
- **Colours.** Use `Palette` (dynamic colours following the theme), not fixed colours. The theme is applied with
  `NSApp.appearance`; the dark values come from Copy 'Em.
- **Menu bar icon may be invisible on the user's machine**: Bartender hides it. That is why Quit is also in the
  gear menu. Don't "fix" it in code.
- **Bash 3.2.** `/bin/bash` of macOS is old; scripts follow the `bash-scripting` skill.

## How to extend

| task | where |
| --- | --- |
| new setting | field with default in `Config` (`AppModel.swift`), control in a tab of `Settings/BasicTabs.swift`, react in `AppDelegate.configChanged` or `PopupController.configChanged` if needed |
| new column or table | new migration in `Database.swift`, queries in `ItemStore.swift`, test in `StoreTests.swift` |
| new sort order | case in `SortOrder` + `ORDER BY` in `ItemStore.list`; the menu in `TopBar` lists all cases |
| new clipboard type | `TypeDetector` (`imageTypes`, `read`, `resolve`), `Paster.representations` for writing it back, drawing in `ItemCell` and `PreviewPanel` |
| new key in the popup | `PopupController.handleKey`, the table in `ShortcutsTab` and in `README.md` |
| new button in the popup | `PopupBars.swift` with `IconButtonStyle` |
| new transformer option | field in `Transformer`, use in `TransformPipeline.step`, editor in `TransformersTab.swift`, test in `TransformTests.swift` |
| new permission | check and link in `Permissions.swift`, row in `PermissionsTab` |
| new icon | `stopsopa_icons` skill; svg files go to `Resources/icons`, listed in `ai.md` |
| app icon | change the svg or `scripts/make-icon.swift`, run it, commit `Resources/AppIcon.icns` |
| new xx command | `xx.ts`, following the `xx` skill |

Logic which can live without UI goes to `ClipboardCore` with a test. The app target has no tests.

## Testing

- `swift test`: the store, type detection, MIME rules, the script runner and the pipeline (18 tests).
- The UI has no automated tests. It was checked by building a throwaway copy of the app whose `main.swift` fills
  a temporary database, drives `PopupController` with synthetic key and mouse events and saves snapshots with
  `cacheDisplay`. If you do that: make the test window unable to take the keyboard (`canBecomeKey` false,
  activation policy `.prohibited`, `alphaValue = 0`), otherwise it steals the user's keystrokes; use a temporary
  database, never the user's; don't touch `dist/` or the running app, the user is using them.
- Not coverable that way, ask the user to try: the real ⌘V into another app, the global shortcut, permissions,
  hover and cursor, the save dialog.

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
- Added later: theme setting, resize handle, version label, app icon, Quit in the gear menu, the preview beside
  the popup.
- Still left out: quick-paste keys, starred items, filters by app and type, pausing, manual ordering, rich text.
