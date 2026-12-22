import SwiftUI

enum SettingsTab: Hashable { case general, shortcuts, appearance, transformers, permissions }

@MainActor final class SettingsWindow {
    private final class Selection: ObservableObject { @Published var tab = SettingsTab.general }

    private let selection = Selection()
    private let model: AppModel
    private let onRecording: (Bool) -> Void
    private var window: NSWindow?

    /// `onRecording` is told when a shortcut is being recorded, to free the current one.
    init(model: AppModel, onRecording: @escaping (Bool) -> Void) {
        self.model = model
        self.onRecording = onRecording
    }

    func show(_ tab: SettingsTab) {
        selection.tab = tab
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(
                rootView: Root(selection: selection, model: model, onRecording: onRecording)))
            window.title = "Clipboard Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            // Large enough to show the whole Transformers tab without scrolling.
            window.setContentSize(NSSize(width: 1056, height: 785))
            window.center()
            // A size or position chosen by the user wins over the default from the next opening on.
            window.setFrameAutosaveName("Settings")
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private struct Root: View {
        @ObservedObject var selection: Selection
        let model: AppModel
        let onRecording: (Bool) -> Void

        var body: some View {
            TabView(selection: $selection.tab) {
                Tab("General", systemImage: "gearshape", value: .general) { GeneralTab(model: model) }
                Tab("Shortcuts", systemImage: "keyboard", value: .shortcuts) {
                    ShortcutsTab(model: model, onRecording: onRecording)
                }
                Tab("Appearance", systemImage: "eye", value: .appearance) { AppearanceTab(model: model) }
                Tab("Transformers", systemImage: "wand.and.stars", value: .transformers) {
                    TransformersTab(model: model)
                }
                Tab("Permissions", systemImage: "lock", value: .permissions) { PermissionsTab(model: model) }
            }
            // The tab bar sits on the top edge of the tab view: without this gap it touches the title bar.
            .padding(.top, 12)
            .frame(minWidth: 680, minHeight: 460)
        }
    }
}
