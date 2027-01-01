import AppKit
import ClipboardCore
import Combine

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private lazy var monitor = PasteboardMonitor(model: model)
    private lazy var popup = PopupController(
        model: model, openSettings: { [weak self] tab in self?.settings.show(tab) },
        openEditor: { [weak self] item in self?.openEditor(item) },
        pickColor: { [weak self] in self?.colorPicker.start() })
    private lazy var colorPicker = makeColorPicker()
    private let floatingImage = FloatingImage()
    private lazy var selection = SelectionWatcher { [weak self] image, point in
        self?.showFloating(image, "Selected image", near: point)
    }
    private var editors: [EditorWindowController] = []
    private lazy var settings = SettingsWindow(model: model) { [weak self] recording in
        self?.setHotKey(active: !recording)
    }
    private lazy var hotKey = HotKey { [weak self] in self?.popup.toggle() }
    private lazy var permissions = DatabasePermissionsWindow(model: model) { [weak self] in
        self?.settings.show(.general)
    }
    private var statusItem: NSStatusItem?
    private var subscriptions: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Tooltips (.help, toolTip) almost at once, macOS waits 1.5 s. In milliseconds, read by AppKit
        // before the first tooltip. Undocumented: should it be gone one day, they are only slow again.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 50])
        NSApp.appearance = model.config.theme.appearance
        NSApp.mainMenu = makeMainMenu()
        makeStatusItem()

        model.onHistoryChange = { [weak self] in self?.popup.historyChanged() }
        model.onTokenCopied = { [weak self] image in
            self?.showFloating(image, "Saved as image", near: NSEvent.mouseLocation)
        }
        selection.setEnabled(model.config.previewSelectedTokens)
        model.onConfigChange = { [weak self] old in self?.configChanged(from: old) }
        permissions.start()
        model.openDatabase()
        setHotKey(active: true)
        monitor.start()

        if model.databaseError != nil {
            // A file refused for its permissions has its own window, which explains more.
            if model.permissionProblem == nil { settings.show(.general) }
        } else if !Permissions.clipboardAllowed || !Permissions.accessibilityAllowed {
            settings.show(.permissions)
        }
    }

    /// The settings file is written a moment after a change, here the last one must not be lost.
    func applicationWillTerminate(_ notification: Notification) {
        model.flushSettingsFile()
    }

    /// Opening the app again (Finder, Spotlight) shows Settings, as there is no Dock icon.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settings.show(.general)
        return false
    }

    private func configChanged(from old: Config) {
        if old.openShortcut != model.config.openShortcut { setHotKey(active: true) }
        if old.theme != model.config.theme { NSApp.appearance = model.config.theme.appearance }
        selection.setEnabled(model.config.previewSelectedTokens)
        popup.configChanged(from: old)
    }

    /// The preview of a cpavif_ image, at the size the user gave it last time.
    private func showFloating(_ image: ClipContent, _ title: String, near point: NSPoint) {
        floatingImage.onResize = { [weak self] size in
            self?.model.config.floatingWidth = size.width
            self?.model.config.floatingHeight = size.height
        }
        let config = model.config
        floatingImage.show(
            image, title: title, near: point,
            size: config.floatingWidth > 0 && config.floatingHeight > 0
                ? CGSize(width: config.floatingWidth, height: config.floatingHeight) : nil)
    }

    /// The picker reads the screen only between its start (the eyedropper of the popup) and
    /// the click which takes a colour.
    private func makeColorPicker() -> ScreenColorPicker {
        let picker = ScreenColorPicker()
        picker.onPick = { [weak self] in self?.colorPicked($0) }
        picker.onPermissionMissing = { [weak self] in
            // The first call makes macOS ask and puts the app on the list of Screen Recording.
            CGRequestScreenCaptureAccess()
            self?.settings.show(.permissions)
        }
        picker.onFailure = { [weak self] in self?.popup.report($0) }
        return picker
    }

    /// A picked colour goes to the system clipboard as "#rrggbb" and to the history as a
    /// colour item. The clipboard gets the marker of this app, otherwise the monitor would
    /// save the same text a second time as plain text.
    private func colorPicked(_ color: ColorValue) {
        let text = Data(color.hex.utf8)
        Paster.write([(PasteboardMonitor.ownContent, Data()), (.string, text)])
        guard let store = model.store else { return }
        do {
            try store.add(
                ClipContent(mime: ColorValue.mime, data: text), sourceApp: nil, limit: model.config.itemLimit)
        } catch {
            model.databaseFailed(error)
        }
        popup.historyChanged()
    }

    private func openEditor(_ item: ItemSummary) {
        if let open = editors.first(where: { $0.itemID == item.id }) { return open.show() }
        guard let store = model.store else { return }
        // The editor activates this app. After saving, the app the user came from gets the
        // keyboard back, so the new version can be pasted into it from the list.
        let previous = NSWorkspace.shared.frontmostApplication
        let editor = EditorWindowController(
            item: item, store: store, compare: model.config.editorCompare,
            // The same place of the comparison bar for the next image.
            onCompare: { [weak self] in self?.model.config.editorCompare = $0 },
            onSaved: { [weak self] version, parent in
                previous?.activate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    self?.popup.reveal(version, in: parent)
                }
            },
            onClose: { [weak self] closed in self?.editors.removeAll { $0 === closed } })
        guard let editor else { return }
        editors.append(editor)
        editor.show()
    }

    private func setHotKey(active: Bool) {
        if active {
            model.shortcutWarning = hotKey.register(model.config.openShortcut)
        } else {
            hotKey.unregister()
        }
    }

    /// Copied into the app by scripts/build-app.sh. As a template it takes the colour of the menu bar.
    private static let menuBarIcon: NSImage? = {
        let image = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "svg")
            .flatMap(NSImage.init(contentsOf:))
            ?? NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: nil)
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        image?.accessibilityDescription = "Clipboard"
        return image
    }()

    private func makeStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // A fixed name lets macOS and menu bar managers remember where the user put it.
        item.autosaveName = "Clipboard"
        let menu = NSMenu()
        menu.addItem(withTitle: "Show Clipboard", action: #selector(showPopup), keyEquivalent: "")
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Clipboard", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        for entry in menu.items where entry.action != #selector(NSApplication.terminate) {
            entry.target = self
        }
        item.menu = menu
        statusItem = item

        model.$hasUnseenFailure.combineLatest(model.$databaseError)
            .sink { [weak item] failed, databaseError in
                let warning = failed || databaseError != nil
                item?.button?.image = warning
                    ? NSImage(
                        systemSymbolName: "exclamationmark.triangle",
                        accessibilityDescription: "Clipboard, needs attention")
                    : Self.menuBarIcon
            }
            .store(in: &subscriptions)
    }

    @objc private func showPopup() { popup.show() }

    @objc private func showSettings() {
        settings.show(model.hasUnseenFailure ? .transformers : .general)
    }

    /// Never visible, but ⌘C, ⌘V and similar keys in text fields need these entries.
    private func makeMainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        let main = NSMenu()
        for submenu in [NSMenu(title: "App"), edit, window] {
            let entry = NSMenuItem()
            entry.submenu = submenu
            main.addItem(entry)
        }
        return main
    }
}
