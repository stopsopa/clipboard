# Showing a `cpavif_` image when its text is selected in another app

An experiment, off by default. This document says what it does, how to try it, and how to decide whether it
stays.

## What it is



Normally the image of a `cpavif_` text is shown after the text is **copied**. With this switch on, it is
enough to **select** the text (double click, or drag) in another app: a small window with the image appears at
the mouse. Nothing is saved to the history, and the clipboard is not touched.

How: macOS has no event "text was selected". So after every release of the left mouse button the app asks the
frontmost app for its selected text through Accessibility (the permission already used for pasting), and shows
the image when that text is exactly one `cpavif_` text. Code: `Sources/ClipboardApp/SelectionWatcher.swift`.

This is the weak point: **each app decides whether it tells its selection**. Native macOS apps mostly do,
Electron and Chromium apps mostly don't. Nothing in this app can change that.

## Switch it on

One of:

- Settings > General > "Show the image when a cpavif_ text is selected in another app (experimental)"
- `~/.clipboard/config.yaml`: `show_selected_cpavif: true`

Accessibility must be allowed (Settings > Permissions shows it).

## Get a text to test with

1. Copy any image (a screenshot is fine).
2. Open the history, select the image, press ↩ and choose **Text (cpavif_…)**. Do this once in each app of the
   table below, so the text is there to be selected.

A small image keeps the text short and the test quick: open the image in the editor (E), set the size to about
20 %, save, and paste that version.

## The test, per app

In each app:

| step | do | expected |
| --- | --- | --- |
| 1 | double click the pasted text | window with the image at the mouse, title "Selected image", within half a second |
| 2 | press Esc, or click the x of that window | it closes |
| 3 | drag over the whole text from its first to its last character | the window appears again |
| 4 | drag over a part of the text only | nothing appears |
| 5 | select ordinary text | nothing appears |
| 6 | open the history | the list has not changed: nothing was saved by selecting |

Fill in what happens (the first two rows are what was measured while building it, to be confirmed):

| app | step 1 | step 3 | notes |
| --- | --- | --- | --- |
| iTerm2 | expected to work | expected to work | |
| Terminal | | | |
| TextEdit | | | |
| Notes | | | |
| Safari (a text field, and text of a page) | | | |
| Chrome / Brave | expected not to work | | selection not exposed without extra settings |
| VS Code | expected not to work | | Electron |
| Slack | | | Electron |
| the app you would use it in most | | | |

Two more checks, once:

| check | do | expected |
| --- | --- | --- |
| long text | paste the text of a full screenshot into iTerm2 and double click it | the image appears; note how long it takes |
| wrapped text | make the terminal narrow, so the text takes many lines, and double click | the image appears (line breaks are ignored) |
| switched off | switch the setting off, select the text again | nothing appears |
| cost | leave it on for a day of normal work | no delay after clicks, no app behaves differently |

## When something doesn't work

Nothing appears in an app:

1. Check Accessibility in Settings > Permissions.
2. Check that the app exposes its selection at all. Select the text there and run in a terminal within 5
   seconds of switching back to that app:

   ```sh
   sleep 5; osascript -e 'tell application "System Events" to get value of attribute "AXSelectedText" of (value of attribute "AXFocusedUIElement" of (first process whose frontmost is true))'
   ```

   - it prints the text: the app is fine, the fault is in Clipboard: report it
   - an error or nothing: the app doesn't expose its selection, this feature can't work there

## Decide

Keep it when it works in the apps where `cpavif_` texts are really read (a terminal, most of all), and the day
of use showed no cost. Drop it when it works in too few of them: the image is one ⌘C away in every app anyway,
and that path needs nothing from the other app.

Dropping it means: remove `SelectionWatcher.swift`, `Config.previewSelectedTokens`, the key
`show_selected_cpavif` of the settings file, the switch in Settings > General, and this document.
