import AppKit

/*
 Only one Clipboard runs at a time.

 Two of them (for example the installed app and a build from dist/) would both record every
 copy into the same history file and fight over the global shortcut. So a second one, started
 while one is running, brings the running one forward (it shows its Settings, as it does when
 it is opened again from Finder) and quits at once.

 Apps are told apart by their bundle id:
 - `swift run` has none, so a development run is never stopped by this
 - a build from dist/ has the same one as the installed app. To run it next to the installed
   one on purpose, start it with the environment variable CLIPBOARD_ALLOW_SECOND set:
     CLIPBOARD_ALLOW_SECOND=1 dist/Clipboard.app/Contents/MacOS/ClipboardApp
 */
func quitWhenAlreadyRunning() {
    guard ProcessInfo.processInfo.environment["CLIPBOARD_ALLOW_SECOND"] == nil,
          let bundleID = Bundle.main.bundleIdentifier,
          let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
              .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })
    else { return }

    // The other one may be on its way out: `xx run` stops the running app and starts the new
    // build right after it. It gets a moment to go, then this one starts as usual. Asked from
    // the system by its process id, the list of running apps is not up to date that quickly.
    let pid = running.processIdentifier
    for _ in 0..<15 {
        if kill(pid, 0) != 0 { return }
        Thread.sleep(forTimeInterval: 0.1)
    }

    if let url = running.bundleURL {
        // Opening the bundle of an app which runs sends it "open again", nothing new starts.
        // The answer comes on another thread; without waiting for it this process would be
        // gone before the message is sent.
        let sent = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in
            sent.signal()
        }
        _ = sent.wait(timeout: .now() + 2)
    } else {
        running.activate()
    }
    exit(0)
}

quitWhenAlreadyRunning()

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
