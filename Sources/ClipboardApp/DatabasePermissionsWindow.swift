import ClipboardCore
import Combine
import SwiftUI

/*
 The window shown when the history file was refused because of its permissions.

 Why a window of its own and not a line in Settings: the app does not open such a file at
 all (see `DatabasePermissions` in ClipboardCore), so nothing is recorded and the history
 window is empty. That needs more words than an error line has room for: what is wrong, with
 which files, why it matters, and how to fix it.

 How it works:
 1. `start` watches `AppModel.permissionProblem`. The model sets it whenever a history file
    is refused: when the app starts, when another file is chosen in Settings, and when the
    permissions change while the app runs (checked at every copy).
 2. While it is set the window is shown. It lists the files with their permissions and the
    command which fixes them, and offers to run the same fix itself.
 3. After a fix (here or in a terminal, then "Check Again") the model opens the file. That
    clears `permissionProblem`, and the window closes by itself.
 Closing the window by hand fixes nothing: the file stays refused, and "Try Again" in
 Settings > General brings the window back.
 */
@MainActor final class DatabasePermissionsWindow {
    private let model: AppModel
    private let openSettings: () -> Void
    private var window: NSWindow?
    private var subscription: AnyCancellable?

    init(model: AppModel, openSettings: @escaping () -> Void) {
        self.model = model
        self.openSettings = openSettings
    }

    func start() {
        // A moment later: the value is published before the model holds it.
        subscription = model.$permissionProblem.receive(on: DispatchQueue.main).sink { [weak self] path in
            if path == nil { self?.window?.close() } else { self?.show() }
        }
    }

    private func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: DatabasePermissionsView(
                model: model,
                openSettings: { [weak self] in self?.openSettings() },
                close: { [weak self] in self?.window?.close() })))
            window.title = "Clipboard: history file"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct DatabasePermissionsView: View {
    @ObservedObject var model: AppModel
    let openSettings: () -> Void
    let close: () -> Void
    /// What went wrong with the last try to fix or to open the file.
    @State private var message: String?
    @State private var copied = false

    private var needed: String { String(DatabasePermissions.required, radix: 8) }

    var body: some View {
        // The path is gone in the moment the file was opened, just before the window closes.
        if let path = model.permissionProblem {
            content(path)
        }
    }

    private func content(_ path: String) -> some View {
        let command = DatabasePermissions.command(for: path)
        return VStack(alignment: .leading, spacing: 14) {
            Label("The history file is not private", systemImage: "lock.open.trianglebadge.exclamationmark.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.orange)
            Text("""
                Clipboard keeps everything you copy in this file, passwords among it. Its permissions \
                let other users of this computer open it. So Clipboard has not opened the file: \
                nothing is recorded and the history is not shown until this is fixed.
                """)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(DatabasePermissions.files(of: path), id: \.self) { file in
                    let mode = DatabasePermissions.mode(of: file) ?? 0
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(mode, radix: 8))
                            .foregroundStyle(mode & 0o077 == 0 ? Color.green : Color.red)
                        Text(SettingsFile.abbreviate(file, home: NSHomeDirectory()))
                    }
                }
                Text("Needed: \(needed) (only you may read and write the file).")
                    .font(.callout).foregroundStyle(.secondary).padding(.top, 2)
            }
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)

            VStack(alignment: .leading, spacing: 6) {
                Text("Fix it with this command in Terminal, then press “Check Again”:")
                HStack(alignment: .top) {
                    Text(command)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    Button(copied ? "Copied" : "Copy") { copy(command) }
                }
                Text("Or let Clipboard run the same command with “Fix Permissions”.")
            }

            Text("""
                The file may have been open to others for some time: think about what was in the history. \
                If the permissions can't be changed, the file is on a volume which has none (exFAT, most \
                network shares). Then keep the history on the disk of this Mac: Settings > General > New File…
                """)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let message {
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Button("Open Settings", action: openSettings)
                Spacer()
                Button("Close", action: close)
                Button("Check Again") { message = model.openRefusedDatabase() }
                Button("Fix Permissions") { fix(path) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
    }

    private func copy(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private func fix(_ path: String) {
        do {
            try DatabasePermissions.fix(path)
            message = model.openRefusedDatabase()
        } catch {
            message = "The permissions could not be changed: \(error.localizedDescription)"
        }
    }
}
