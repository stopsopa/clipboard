# Project review

Date: 2026-12-24. Scope: every file in `Sources/`, `Package.swift`, `scripts/*.sh`,
`.github/workflows/*.yml`. Docs, `xx.ts`, `dist/` and `__linked/` were not read.

Every finding came from reading the code. Findings which are closed (fixed or abandoned) are
in `FIXED.md` with their number, what was wrong and what was done. This file holds only what
is still open.

## Open findings

None. The last one, 2.5, was tried and not confirmed, see `FIXED.md`.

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
