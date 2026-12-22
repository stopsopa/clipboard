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
                rootView: Root(selection: selection, model: model, onRecording: onRecording) { [weak self] in
                    // Not in the middle of a layout pass, which reports the height.
                    let height = $0
                    DispatchQueue.main.async { self?.fit(height: height) }
                }))
            // Known before the first layout, which already asks for a height.
            self.window = window
            window.title = "Clipboard Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            // Only the width matters: the height follows the content of the tab (`fit`).
            window.setContentSize(NSSize(width: 1056, height: 785))
            window.center()
            // A size or position chosen by the user wins over the default from the next opening on.
            window.setFrameAutosaveName("Settings")
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// Makes the window as tall as its content needs (`height`, without the title bar), so no
    /// tab has to scroll. The top edge stays in place. A screen which is too low wins: then
    /// the tab scrolls.
    private func fit(height: CGFloat) {
        guard let window, let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        var frame = window.frame
        let titleBar = frame.height - window.contentLayoutRect.height
        let target = min((height + titleBar).rounded(.up), screen.height)
        guard abs(target - frame.height) >= 1 else { return }
        frame.origin.y = max(frame.maxY - target, screen.minY)
        frame.size.height = target
        window.setFrame(frame, display: true)
    }

    private struct Root: View {
        @ObservedObject var selection: Selection
        let model: AppModel
        let onRecording: (Bool) -> Void
        /// Gets the height the window content needs to show the selected tab without scrolling.
        let onFit: (CGFloat) -> Void
        /// Height of the bar with the tabs, and of the whole form of the selected tab
        /// (reported by `fitsWindow`).
        @State private var bar: CGFloat = 0
        @State private var form: CGFloat = 0

        /// Neither of the two depends on the height of the window, so changing the window
        /// can't change the answer.
        private func fit() {
            guard bar > 0, form > 0 else { return }
            onFit(bar + form)
        }

        // Own tab bar and not TabView: the form of a tab has to tell its height to this view,
        // and nothing measured inside the system's TabView was stable when the window changed.
        var body: some View {
            VStack(spacing: 0) {
                Picker("Tab", selection: $selection.tab) {
                    Text("General").tag(SettingsTab.general)
                    Text("Shortcuts").tag(SettingsTab.shortcuts)
                    Text("Appearance").tag(SettingsTab.appearance)
                    Text("Transformers").tag(SettingsTab.transformers)
                    Text("Permissions").tag(SettingsTab.permissions)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                // The line below the bar counts too, or the form is one point short.
                .padding(.bottom, 1)
                .overlay(alignment: .bottom) { Divider() }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bar = $0 }
                Group {
                    switch selection.tab {
                    case .general: GeneralTab(model: model)
                    case .shortcuts: ShortcutsTab(model: model, onRecording: onRecording)
                    case .appearance: AppearanceTab(model: model)
                    case .transformers: TransformersTab(model: model)
                    case .permissions: PermissionsTab(model: model)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // No minimal height: the window follows the content of the tab.
            .frame(minWidth: 680)
            .onPreferenceChange(FormHeight.self) { form = $0 }
            .onChange(of: form) { fit() }
            .onChange(of: bar) { fit() }
        }
    }
}

/// Height of the whole content of the form of the tab on screen.
struct FormHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    /// For the form of a tab in Settings: reports its height, so that the window can grow to
    /// show all of it. The form is laid out at its full height inside a scroll view, which
    /// scrolls only when the screen is too low for the window.
    func fitsWindow() -> some View { modifier(FitsWindow()) }
}

private struct FitsWindow: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content form: Content) -> some View {
        ScrollView {
            form
                .scrollDisabled(true)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .preference(key: FormHeight.self, value: height)
    }
}
