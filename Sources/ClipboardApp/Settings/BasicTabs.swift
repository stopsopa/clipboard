import Carbon.HIToolbox
import ClipboardCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// A path shown with "~" for the home folder, and two small buttons which copy it: in that
/// short form (for a shell or a settings file) and as the full absolute path.
private struct PathText: View {
    let path: String
    /// Which button was pressed last, to show a check mark for a moment.
    @State private var copied: String?
    /// The button under the mouse.
    @State private var hovered: String?

    private var short: String { SettingsFile.abbreviate(path, home: NSHomeDirectory()) }

    var body: some View {
        HStack(spacing: 6) {
            Text(short).textSelection(.enabled).multilineTextAlignment(.trailing)
            button("house", copies: short, help: "Copy the path with ~ for the home folder:\n\(short)")
            button("doc.on.doc", copies: path, help: "Copy the full path:\n\(path)")
        }
    }

    private func button(_ symbol: String, copies text: String, help: String) -> some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = symbol
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if copied == symbol { copied = nil } }
        } label: {
            Image(systemName: copied == symbol ? "checkmark" : symbol)
                .font(.system(size: 11))
                .foregroundStyle(hovered == symbol ? .primary : .secondary)
                .frame(width: 22, height: 22)
                // Lights up under the mouse, darker while pressed.
                .background(
                    .primary.opacity(hovered == symbol ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .onHover { inside in
            if inside { hovered = symbol } else if hovered == symbol { hovered = nil }
        }
        // Own tooltip: the one of the system (.help) appears only after a long wait.
        .popover(
            isPresented: Binding(get: { hovered == symbol }, set: { if !$0 && hovered == symbol { hovered = nil } }),
            arrowEdge: .top
        ) {
            Text(help).font(.callout).padding(8).fixedSize()
        }
        .accessibilityLabel(help)
    }
}

struct GeneralTab: View {
    @ObservedObject var model: AppModel
    @State private var error: String?
    @State private var newPath: String?
    @State private var limit = 1000
    @State private var launchAtLogin = Permissions.loginItemEnabled

    private static let types = DatabaseFileName.extensions.compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        Form {
            Section("Database") {
                LabeledContent("File") { PathText(path: model.config.databasePath) }
                LabeledContent("Size", value: size)
                HStack {
                    Button("New File…", action: chooseNew)
                    Button("Open Existing…", action: chooseExisting)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(
                            [URL(fileURLWithPath: model.config.databasePath)])
                    }
                    if model.databaseError != nil {
                        Button("Try Again") { model.openDatabase() }
                    }
                }
                if let message = error ?? model.databaseError {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            }
            Section("History") {
                TextField("Maximum number of items", value: $limit, format: .number)
                    .onSubmit(saveLimit)
                HStack {
                    Text("0 means unlimited. The least recently used items are removed first.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Apply", action: saveLimit).disabled(limit == model.config.itemLimit)
                }
            }
            Section("Images as text") {
                Toggle("Show the image when a cpavif_ text is selected in another app (experimental)",
                       isOn: $model.config.previewSelectedTokens)
                Text("""
                    Reads the selected text through the Accessibility permission, so it works only in \
                    apps which expose their selection. How to try it: SHOW_IN_OTHER_APPS.md in the repository.
                    """)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Settings file") {
                LabeledContent("File") { PathText(path: AppModel.settingsPath) }
                HStack {
                    Text("Holds everything set in this window. It can be edited by hand, changes are taken over in a moment.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: AppModel.settingsPath)])
                    }
                }
                if let message = model.settingsError {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                if let message = model.settingsWarning {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Toggle("Watch the file and take over its changes", isOn: $model.config.watchSettingsFile)
                ScrollViewReader { scroll in
                    ScrollView {
                        Text(model.settingsLog.joined(separator: "\n"))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                            .id("log")
                    }
                    .frame(height: 84)
                    // The form around it must not scroll (`fitsWindow`), this log must.
                    .scrollDisabled(false)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                    // The newest line is the last one.
                    .onChange(of: model.settingsLog, initial: true) { scroll.scrollTo("log", anchor: .bottom) }
                }
            }
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
            }
            Section {
                HStack {
                    Text("Stops recording the clipboard until the app is opened again.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit Clipboard") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .fitsWindow()
        .onAppear {
            limit = model.config.itemLimit
            launchAtLogin = Permissions.loginItemEnabled
        }
        // A change of max_items in the settings file while this tab is open: without this the
        // field kept the old number and "Apply" would write it back.
        .onChange(of: model.config.itemLimit) { _, new in limit = new }
        .confirmationDialog(
            "Copy the current history to the new file?",
            isPresented: Binding(get: { newPath != nil }, set: { if !$0 { newPath = nil } }),
            presenting: newPath
        ) { path in
            Button("Copy History") { move(to: path, copy: true) }
            Button("Start Empty") { move(to: path, copy: false) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("The current file is kept either way.") }
    }

    private var size: String {
        let path = model.config.databasePath
        let bytes = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
        let count = (try? model.store?.count()) ?? 0
        return "\(count) items, " + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Applied on demand rather than while typing: "1" on the way to "1500" would delete history.
    private func saveLimit() {
        limit = max(0, limit)
        model.config.itemLimit = limit
        model.applyLimit()
    }

    private func chooseNew() {
        let panel = NSSavePanel()
        // Without extension: the panel shows and adds ".sqlite" itself.
        panel.nameFieldStringValue = "clipboard"
        panel.isExtensionHidden = false
        panel.allowedContentTypes = Self.types
        panel.message = "Choose where to keep the clipboard history"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = DatabaseFileName.normalize(url).path
        if FileManager.default.fileExists(atPath: path) {
            error = "\((path as NSString).lastPathComponent) already exists there. Use “Open Existing…” to switch to it."
        } else if model.store == nil {
            move(to: path, copy: false)
        } else {
            newPath = path
        }
    }

    private func chooseExisting() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Self.types
        if panel.runModal() == .OK, let path = panel.url?.path { move(to: path, copy: false) }
    }

    private func move(to path: String, copy: Bool) {
        do {
            try model.switchDatabase(to: path, copyHistory: copy)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        guard on != Permissions.loginItemEnabled else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            self.error = error.localizedDescription
        }
        launchAtLogin = Permissions.loginItemEnabled
    }
}

struct ShortcutsTab: View {
    @ObservedObject var model: AppModel
    let onRecording: (Bool) -> Void

    var body: some View {
        Form {
            Section {
                LabeledContent("Open clipboard") {
                    ShortcutRecorder(
                        shortcut: $model.config.openShortcut, taken: model.config.searchShortcut,
                        onRecording: onRecording)
                }
                LabeledContent("Search in the clipboard window") {
                    ShortcutRecorder(
                        shortcut: $model.config.searchShortcut, taken: model.config.openShortcut,
                        onRecording: onRecording)
                }
            }
            if let warning = model.shortcutWarning {
                Section {
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Button("Open Keyboard Settings", action: Permissions.openKeyboardSettings)
                }
            }
            Section("In the clipboard window") {
                LabeledContent("Paste", value: "↩, or click the left third; an image then asks how (↑ ↓ ↩)")
                LabeledContent("Preview", value: "Space, or click the middle; ⇥ switches Text / Markdown")
                LabeledContent("Edit an image", value: "E, or click the right third")
                LabeledContent("Versions of an image", value: "→ show, ← hide")
                LabeledContent("Delete", value: "⌫ or ✕ in the row")
                LabeledContent("Close", value: "⎋")
            }
        }
        .formStyle(.grouped)
        .fitsWindow()
    }
}

struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut
    /// The other shortcut of the app, which this one must not equal: the one which opens the
    /// window works in every app, so the same keys would never reach the search.
    let taken: Shortcut
    let onRecording: (Bool) -> Void
    @State private var monitor: Any?

    var body: some View {
        Button(monitor == nil ? shortcut.label : "Press keys… (⎋ cancels)") {
            if monitor == nil { start() } else { stop() }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        onRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let pressed = Shortcut(event: event)
            if pressed.isUsable && pressed != taken {
                shortcut = pressed
                stop()
            } else if Int(event.keyCode) == kVK_Escape {
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        onRecording(false)
    }
}

struct AppearanceTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $model.config.theme) {
                    ForEach(Theme.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("List") {
                Stepper("Lines of text per item: \(model.config.previewLines)",
                        value: $model.config.previewLines, in: 1...20)
            }
            Section("Image thumbnails") {
                Stepper("Maximum width: \(model.config.thumbnailWidth)",
                        value: $model.config.thumbnailWidth, in: 40...1200, step: 20)
                Stepper("Maximum height: \(model.config.thumbnailHeight)",
                        value: $model.config.thumbnailHeight, in: 20...800, step: 20)
            }
        }
        .formStyle(.grouped)
        .fitsWindow()
    }
}

struct PermissionsTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        // System Settings sends no notification, so the status is simply read every second.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Form {
                Section("Required") {
                    row("Paste from Other Apps", Permissions.clipboardAllowed,
                        "Records what you copy without asking every time. Choose “Allow”.",
                        Permissions.openClipboardSettings)
                    row("Accessibility", Permissions.accessibilityAllowed,
                        "Pastes the chosen item into the app you are using. Without it, items are only copied.",
                        Permissions.openAccessibilitySettings)
                    row("Database file", model.databaseError == nil && fileWritable,
                        model.databaseError ?? "Needed when the file is in Documents, Desktop or a similar folder.",
                        Permissions.openFilesSettings)
                }
                Section("Optional") {
                    row("Launch at login", Permissions.loginItemEnabled,
                        "Turn it on in General, or allow it in System Settings.",
                        SMAppService.openSystemSettingsLoginItems)
                    row("Screen Recording", Permissions.screenCaptureAllowed,
                        "Needed by the colour picker. The screen is read only while the picker is open. "
                            + "macOS may ask to restart the app after allowing it.",
                        Permissions.openScreenCaptureSettings)
                }
            }
            .formStyle(.grouped)
            .fitsWindow()
        }
    }

    private var fileWritable: Bool {
        FileManager.default.isWritableFile(atPath: model.config.databasePath)
    }

    private func row(_ title: String, _ ok: Bool, _ text: String, _ open: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
                .accessibilityLabel(ok ? "Enabled" : "Not enabled")
            VStack(alignment: .leading) {
                Text(title)
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open Settings", action: open)
        }
    }
}
