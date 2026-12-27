import AppKit
import Carbon.HIToolbox
import ClipboardCore
import Combine
import SwiftUI

/// The history window: list, keyboard handling and the paste sequence.
@MainActor final class PopupController: NSObject {
    private let model: AppModel
    private let state = PopupState()
    private let openSettings: (SettingsTab) -> Void
    private let openEditor: (ItemSummary) -> Void
    private let pickColor: () -> Void

    private let table = HistoryTable()
    private let searchField = NSSearchField()
    private let searchRow = ColorView(Palette.header)
    private var banner = NSView()
    private lazy var panel = makePanel()
    /// The preview that follows the selection. A pinned one moves to `pinnedPreviews`.
    private var preview = PreviewPanel()
    /// Previews the user pinned. They stay on the screen, also after this window has closed,
    /// until their own button closes them.
    private var pinnedPreviews: [PreviewPanel] = []
    private let thumbnails = ThumbnailLoader()

    /// The rows: top-level items, each followed by its versions when it is in `expanded`.
    private var items: [ItemSummary] = []
    private var expanded: Set<Int64> = []
    /// An image with versions is deleted by the keyboard only after a second press.
    private var confirmDeleteID: Int64?
    private let pasteMenu = PasteMenu()
    /// The image the paste menu is open for.
    private var pasteMenuItem: Int64?
    private var lastPasteMode = ImagePasteMode.image
    /// The colour whose notations the paste menu lists, nil while it lists the ways to paste an image.
    private var pasteMenuColor: ColorValue?
    /// Which notation of `ColorFormats.all` the last colour was pasted in.
    private var lastColorFormat = 0
    private var layout: RowLayout
    private var outsideClicks: Any?
    private var subscription: AnyCancellable?
    private var pendingPreview: DispatchWorkItem?
    /// The preview follows the selection already on mouse down, so what it showed before the
    /// click is noted here to let a second click on the same item close it.
    private var idShownBeforeClick: Int64?
    /// Changes when the window closes, so a script that finishes later pastes nothing.
    private var session = 0
    /// The app the user worked in last, other than this one. This app stays active after its
    /// Settings or editor window has closed (macOS activates nothing in its place), and ⌘V
    /// would then go to this app, which only beeps. The paste activates this one first.
    private var lastOtherApp: NSRunningApplication?
    private var activations: Any?
    /// The window opened over a normal window of this app (Settings, the editor) that had the
    /// keyboard, so the paste belongs there and no other app is activated.
    private var pasteIntoOwnWindow = false

    /// The history is read in pieces of this many items: the first one when the window opens,
    /// the next ones when the list is scrolled to its end. A history without a limit of items
    /// would otherwise be read as a whole at every opening.
    private static let pageSize = 500
    /// How many top-level items are asked for now, and how many of them came.
    private var shownLimit = PopupController.pageSize
    private var shownTop = 0
    /// More items exist than the list shows.
    private var hasMore: Bool { shownTop < state.count }
    /// The next piece was asked for and is not in the list yet.
    private var loadingMore = false
    /// Typing in the search field searches a moment after the last key, off the main thread.
    private var pendingSearch: DispatchWorkItem?
    /// Changes with every reading of the list, so the result of an older search is dropped.
    private var listGeneration = 0
    /// Changes with every preview asked for or closed, so content which arrives late is dropped.
    private var previewRequest = 0

    init(
        model: AppModel, openSettings: @escaping (SettingsTab) -> Void,
        openEditor: @escaping (ItemSummary) -> Void, pickColor: @escaping () -> Void
    ) {
        self.model = model
        self.openSettings = openSettings
        self.openEditor = openEditor
        self.pickColor = pickColor
        layout = RowLayout(config: model.config)
        super.init()
        subscription = state.$failure.sink { [weak self] in self?.banner.isHidden = $0 == nil }
        pasteMenu.onChoose = { [weak self] in self?.choosePasteRow($0) }
        connect(preview, markdown: model.config.previewMarkdown)
        noteFrontmostApp()
        activations = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteFrontmostApp() }
        }
    }

    private func noteFrontmostApp() {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastOtherApp = front
        }
    }

    private func connect(_ preview: PreviewPanel, markdown: Bool) {
        preview.showsMarkdown = markdown
        preview.onTabChange = { [weak self] in self?.model.config.previewMarkdown = $0 }
        preview.onPin = { [weak self, weak preview] in
            if let preview { self?.keepPinned(preview) }
        }
    }

    /// Lets go of a pinned preview and prepares a new window for the next one.
    private func keepPinned(_ pinnedPreview: PreviewPanel) {
        pinnedPreviews.append(pinnedPreview)
        // Its tabs are its own from now on, the choice for the next text stays as it is.
        pinnedPreview.onTabChange = nil
        pinnedPreview.onPin = nil
        pinnedPreview.onClose = { [weak self, weak pinnedPreview] in
            self?.pinnedPreviews.removeAll { $0 === pinnedPreview }
        }
        preview = PreviewPanel()
        connect(preview, markdown: pinnedPreview.showsMarkdown)
    }

    // MARK: Showing and closing

    func toggle() {
        if panel.isVisible && panel.isKeyWindow { close() } else { show() }
    }

    func show() {
        // A pinned window that is already open only needs the keyboard back.
        if !panel.isVisible {
            state.failure = nil
            state.notice = nil
            place()
            reload(selectFirst: true)
        }
        if !panel.isKeyWindow {
            pasteIntoOwnWindow = NSApp.isActive && NSApp.keyWindow.map { !($0 is NSPanel) } ?? false
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(table)
        if outsideClicks == nil {
            outsideClicks = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.closeUnlessPinned() }
            }
        }
    }

    /// Shows the window with a message in its bottom bar, for something that failed outside of it.
    func report(_ message: String) {
        show()
        state.notice = message
    }

    func close() {
        session += 1
        state.busy = false
        pendingPreview?.cancel()
        pendingSearch?.cancel()
        hidePasteMenu()
        closePreview()
        panel.orderOut(nil)
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        setSearching(false)
    }

    private func closeUnlessPinned() {
        if !state.pinned && panel.isVisible { close() }
    }

    /// Top left corner at the mouse, moved as needed to fit on that screen.
    private func place() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let width = min(model.config.popupWidth, area.width)
        let height = min(model.config.popupHeight, area.height)
        let x = min(max(mouse.x, area.minX), area.maxX - width)
        let y = min(max(mouse.y - height, area.minY), area.maxY - height)
        panel.setFrame(CGRect(x: x, y: y, width: width, height: height), display: true)
    }

    // MARK: List

    func historyChanged() {
        if panel.isVisible { reload(selectFirst: table.selectedRow <= 0) }
    }

    func configChanged(from old: Config) {
        let new = model.config
        layout = RowLayout(config: new)
        if old.thumbnailWidth != new.thumbnailWidth || old.thumbnailHeight != new.thumbnailHeight {
            thumbnails.clear()
        }
        let affectsList = old.sort != new.sort || old.sortReversed != new.sortReversed
            || old.typeFilter != new.typeFilter
            || old.previewLines != new.previewLines || old.thumbnailWidth != new.thumbnailWidth
            || old.thumbnailHeight != new.thumbnailHeight
        if affectsList && panel.isVisible { reload(selectFirst: true) }
    }

    private func reload(selectFirst: Bool) {
        let selected = selectedItem?.id
        // Back at the top of the list only its first piece is needed.
        if selectFirst { shownLimit = Self.pageSize }
        refresh()
        select(selectFirst ? 0 : items.firstIndex { $0.id == selected } ?? 0)
    }

    /// What one reading of the history gives: the rows, how many of them are top-level items,
    /// and how many top-level items exist without the limit.
    private struct Listing: Sendable {
        var rows: [ItemSummary] = []
        var top = 0
        var total = 0
    }

    /// What a reading of the history depends on, taken on the main thread.
    private struct ListQuery: Sendable {
        // Foundation has a type of the same name.
        let sort: ClipboardCore.SortOrder
        let reversed: Bool
        let search: String
        let type: TypeFilter
        let expanded: Set<Int64>
        let limit: Int
    }

    private var listQuery: ListQuery {
        ListQuery(
            sort: model.config.sort, reversed: model.config.sortReversed,
            search: state.searching ? searchField.stringValue : "", type: model.config.typeFilter,
            expanded: expanded, limit: shownLimit)
    }

    /// Reads the database, so it may be slow with a search in a large history.
    nonisolated private static func listing(_ query: ListQuery, in store: ItemStore) throws -> Listing {
        let top = try store.list(
            sort: query.sort, reversed: query.reversed, search: query.search, type: query.type,
            limit: query.limit)
        var result = Listing(top: top.count)
        // Fewer than asked for: that is all of them, no need to count.
        result.total = top.count < query.limit
            ? top.count : try store.count(search: query.search, type: query.type)
        for item in top {
            result.rows.append(item)
            if item.versionCount > 0, query.expanded.contains(item.id) {
                result.rows += try store.versions(of: item.id)
            }
        }
        return result
    }

    private func show(_ listing: Listing) {
        items = listing.rows
        shownTop = listing.top
        state.count = listing.total
        table.reloadData()
    }

    private func refresh() {
        hidePasteMenu()
        // This reading is the newest one: a search still on its way must not replace it.
        pendingSearch?.cancel()
        listGeneration += 1
        var listing = Listing()
        do {
            if let store = model.store { listing = try Self.listing(listQuery, in: store) }
        } catch {
            state.notice = error.localizedDescription
        }
        show(listing)
    }

    /// For typing in the search field: waits for a pause between the keys, searches off the
    /// main thread and shows the result when no newer reading of the list has started since.
    private func searchSoon() {
        pendingSearch?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.search() }
        pendingSearch = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func search() {
        guard panel.isVisible, let store = model.store else { return }
        hidePasteMenu()
        shownLimit = Self.pageSize
        listGeneration += 1
        let generation = listGeneration, query = listQuery
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try Self.listing(query, in: store) }
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == listGeneration, panel.isVisible else { return }
                switch result {
                case .success(let listing): show(listing)
                case .failure(let error):
                    show(Listing())
                    state.notice = error.localizedDescription
                }
                select(0)
            }
        }
    }

    /// The table was scrolled: close to its end the next piece of the history is read.
    @objc private func scrolled() {
        guard hasMore, !loadingMore, table.visibleRect.maxY >= table.bounds.maxY - 600 else { return }
        loadingMore = true
        // Not inside the scrolling itself, which may come from a reload of the table.
        DispatchQueue.main.async { [weak self] in self?.loadMore() }
    }

    private func loadMore() {
        defer { loadingMore = false }
        guard panel.isVisible, hasMore else { return }
        let selected = selectedItem?.id
        shownLimit += Self.pageSize
        refresh()
        // Without `select`, which would scroll back to the selected row.
        if let row = items.firstIndex(where: { $0.id == selected }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
    }

    /// Closes the preview which follows the selection, also one whose content is still loading.
    private func closePreview() {
        previewRequest += 1
        preview.close()
    }

    /// Shows or hides the versions of an image, keeping the selection on the same item.
    private func setVersionsShown(_ shown: Bool, of id: Int64) {
        let selected = selectedItem
        if shown { expanded.insert(id) } else { expanded.remove(id) }
        refresh()
        // A selected version disappears with the list it was in: its image takes the selection.
        let target = !shown && selected?.parentID == id ? id : selected?.id
        select(items.firstIndex { $0.id == target } ?? 0)
    }

    /// After the editor saved a version: the list with that version selected, ready to paste.
    func reveal(_ version: Int64, in parent: Int64) {
        expanded.insert(parent)
        if panel.isVisible { refresh() }
        show()
        if let row = items.firstIndex(where: { $0.id == version }) { select(row) }
    }

    private var selectedItem: ItemSummary? {
        items.indices.contains(table.selectedRow) ? items[table.selectedRow] : nil
    }

    private func select(_ row: Int) {
        guard !items.isEmpty else {
            state.selectedMime = nil
            closePreview()
            return
        }
        // The table reports only a changed row number, not another item in the same row.
        defer { selectionChanged() }
        let row = min(max(row, 0), items.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func selectionChanged() {
        state.selectedMime = selectedItem?.mime
        if pasteMenuItem != selectedItem?.id { hidePasteMenu() }
        if confirmDeleteID != nil && confirmDeleteID != selectedItem?.id {
            confirmDeleteID = nil
            state.notice = nil
        }
        if preview.isVisible && preview.itemID != selectedItem?.id { showPreview() }
    }

    /// Where in its row the item was clicked, see `RowSection`.
    private func clickedSection(_ item: ItemSummary) -> RowSection {
        .at(x: table.clickPoint.x, width: table.bounds.width, item: item)
    }

    /// A click answers by the section of the row it hit: paste at once, preview, or the editor.
    /// Outside the paste section a double click pastes too, so those two wait a moment to
    /// see whether a second click follows.
    @objc private func clicked() {
        guard items.indices.contains(table.clickedRow) else { return }
        let item = items[table.clickedRow], id = item.id
        let section = clickedSection(item)
        pendingPreview?.cancel()
        if section == .paste { return requestPaste(item) }
        let wasShown = idShownBeforeClick == id
        let work = DispatchWorkItem { [weak self] in
            guard let self, panel.isVisible, selectedItem?.id == id else { return }
            if section == .edit {
                edit(item)
            } else if wasShown {
                closePreview()
            } else {
                showPreview()
            }
        }
        pendingPreview = work
        DispatchQueue.main.asyncAfter(deadline: .now() + min(0.25, NSEvent.doubleClickInterval), execute: work)
    }

    @objc private func doubleClicked() {
        pendingPreview?.cancel()
        guard items.indices.contains(table.clickedRow) else { return }
        let item = items[table.clickedRow]
        // In the paste section the first click has pasted a text already. The menu of an
        // image or a colour was closed by the second click, so it is opened again.
        if clickedSection(item) == .paste && !item.isImage && item.color == nil { return }
        requestPaste(item)
    }

    private func edit(_ item: ItemSummary) {
        guard item.isImage else { return }
        pendingPreview?.cancel()
        closePreview()
        if !state.pinned { close() }
        openEditor(item)
    }

    private func delete(_ id: Int64) {
        guard let row = items.firstIndex(where: { $0.id == id }) else { return }
        pendingPreview?.cancel()
        do { try model.store?.delete(id: id) } catch { state.notice = error.localizedDescription }
        if state.failure?.itemID == id { state.failure = nil }
        refresh()
        // The next item takes the place of the deleted one, so the list doesn't jump.
        select(row)
    }

    private func deleteByKey(_ item: ItemSummary) {
        if item.versionCount > 0 && confirmDeleteID != item.id {
            confirmDeleteID = item.id
            state.notice = "Press ⌫ again to delete this image with its \(item.versionCount) versions."
            return
        }
        confirmDeleteID = nil
        state.notice = nil
        delete(item.id)
    }

    // MARK: Keyboard

    private var typingInSearch: Bool { searchField.currentEditor() != nil }

    private func handleKey(_ event: NSEvent) -> Bool {
        // Let an input method finish composing a character first.
        if (searchField.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
        if Shortcut(event: event) == model.config.searchShortcut {
            setSearching(!state.searching)
            return true
        }
        if pasteMenuItem != nil { return handlePasteMenuKey(event) }
        guard event.modifierFlags.intersection(Shortcut.relevant).isEmpty else { return false }

        switch Int(event.keyCode) {
        case kVK_Escape:
            if preview.isVisible { closePreview() } else { close() }
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat, let item = selectedItem { requestPaste(item) }
        case kVK_DownArrow:
            if typingInSearch { panel.makeFirstResponder(table) }
            select(table.selectedRow + 1)
        case kVK_UpArrow:
            if state.searching && table.selectedRow <= 0 {
                panel.makeFirstResponder(searchField)
            } else {
                select(table.selectedRow - 1)
            }
        case kVK_Space where !typingInSearch:
            if let item = selectedItem, item.color != nil {
                requestPaste(item)
            } else if preview.isVisible {
                closePreview()
            } else {
                showPreview()
            }
        case kVK_Delete where !typingInSearch, kVK_ForwardDelete where !typingInSearch:
            // Holding the key must not wipe the history.
            if !event.isARepeat, let item = selectedItem { deleteByKey(item) }
        case kVK_RightArrow where !typingInSearch:
            if let item = selectedItem, item.versionCount > 0 { setVersionsShown(true, of: item.id) }
        case kVK_LeftArrow where !typingInSearch:
            if let item = selectedItem { setVersionsShown(false, of: item.parentID ?? item.id) }
        case kVK_Tab where preview.hasTabs:
            preview.toggleTab()
        case KeyboardLayout.editKey where !typingInSearch:
            if let item = selectedItem { edit(item) }
        default:
            return false
        }
        return true
    }

    private func showPreview() {
        // A colour is shown by its row already, a window with its text would add nothing.
        if selectedItem?.color != nil { return closePreview() }
        guard let id = selectedItem?.id, let store = model.store else { return }
        previewRequest += 1
        let request = previewRequest
        // A large image takes a moment to come out of the database, the list must not wait for it.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let content = (try? store.content(id: id)).flatMap { $0 }
            DispatchQueue.main.async { [weak self] in
                // Dropped when the preview was closed or another item was asked for meanwhile.
                guard let self, let content, request == previewRequest, panel.isVisible,
                      selectedItem?.id == id, let screen = panel.screen else { return }
                preview.show(content, id: id, beside: panel.frame, on: screen)
            }
        }
    }

    private func setSearching(_ on: Bool) {
        guard state.searching != on else { return }
        let hadQuery = !searchField.stringValue.isEmpty
        state.searching = on
        searchRow.isHidden = !on
        searchField.stringValue = ""
        panel.makeFirstResponder(on ? searchField : table)
        if hadQuery && panel.isVisible { reload(selectFirst: true) }
    }

    // MARK: Pasting

    /// A text is pasted at once. An image first asks how: as an image, a file or text.
    /// A colour asks in which notation, the list comes from `ColorFormats.all`.
    private func requestPaste(_ item: ItemSummary) {
        guard item.isImage || item.color != nil else { return paste(item.id) }
        guard let row = items.firstIndex(where: { $0.id == item.id }), let content = panel.contentView
        else { return }
        pendingPreview?.cancel()
        pasteMenuColor = item.color
        if let color = item.color {
            pasteMenu.show(title: "Paste colour as", rows: ColorFormats.all(color).map(\.value))
        } else {
            pasteMenu.show(title: "Paste image as", rows: ImagePasteMode.allCases.map(\.label))
        }
        // Over the paste section of the row (see `RowSection`), at its right end, inside the
        // window: the left third of an image, so the thumbnail stays visible, and the whole
        // row of a colour, where the "x" of the row is left free.
        let rowFrame = table.convert(table.rect(ofRow: row), to: content), size = pasteMenu.size
        let sectionEnd = RowSection.paste.span(width: rowFrame.width, item: item)?.max ?? rowFrame.width
        let margin: CGFloat = item.color == nil ? 8 : 80
        pasteMenu.frame = NSRect(
            x: min(max(rowFrame.minX + sectionEnd - size.width - margin, 8), content.bounds.maxX - size.width - 8),
            y: min(max(rowFrame.midY - size.height / 2, 44), content.bounds.maxY - size.height - 44),
            width: size.width, height: size.height)
        if pasteMenu.superview == nil { content.addSubview(pasteMenu) }
        pasteMenu.isHidden = false
        pasteMenuItem = item.id
    }

    private func hidePasteMenu() {
        pasteMenu.isHidden = true
        pasteMenuItem = nil
        pasteMenuColor = nil
    }

    /// `row` is a notation of the colour, or an `ImagePasteMode`. A row the menu doesn't
    /// have (a digit above its last one) is ignored.
    private func choosePasteRow(_ row: Int) {
        guard let id = pasteMenuItem, pasteMenu.rows.indices.contains(row) else { return }
        let isColor = pasteMenuColor != nil
        hidePasteMenu()
        if isColor {
            paste(id, colorFormat: row)
        } else {
            paste(id, mode: ImagePasteMode(rawValue: row) ?? .image)
        }
    }

    /// Key codes of the digits 1 ... 9, which pick a row of the paste menu at once.
    private static let digitKeys = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]

    /// While the menu is open every key belongs to it. A key it doesn't know closes it.
    private func handlePasteMenuKey(_ event: NSEvent) -> Bool {
        switch Int(event.keyCode) {
        case kVK_UpArrow: pasteMenu.move(by: -1)
        case kVK_DownArrow: pasteMenu.move(by: 1)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // The ↩ which opened the menu may still be held down.
            if !event.isARepeat { choosePasteRow(pasteMenu.selected) }
        default:
            if let row = Self.digitKeys.firstIndex(of: Int(event.keyCode)) {
                choosePasteRow(row)
            } else {
                hidePasteMenu()
            }
        }
        return true
    }

    /// `mode` matters only for an image, `colorFormat` (a row of `ColorFormats.all`) only for a colour.
    private func paste(
        _ id: Int64, transform: Bool = true, mode: ImagePasteMode = .image, colorFormat: Int = 0
    ) {
        lastPasteMode = mode
        lastColorFormat = colorFormat
        guard !state.busy, let store = model.store else { return }
        state.failure = nil
        state.notice = nil
        state.busy = true
        let pipeline = transform ? model.pipeline : TransformPipeline(transformers: [])
        let source = items.first { $0.id == id }?.sourceApp
        let session = session
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                guard var content = try store.content(id: id) else { throw CocoaError(.fileNoSuchFile) }
                // A colour is written in the chosen notation first, so the scripts get what
                // would be pasted. It keeps its type, for the MIME rules of the scripts.
                if content.mime == ColorValue.mime, let color = content.text.flatMap(ColorValue.init(hex:)) {
                    let formats = ColorFormats.all(color)
                    if formats.indices.contains(colorFormat) {
                        content = ClipContent(mime: ColorValue.mime, data: Data(formats[colorFormat].value.utf8))
                    }
                }
                return try Paster.representations(
                    of: try pipeline.run(content, phase: .paste, sourceApp: source),
                    mode: mode, itemID: id,
                    // Copying this text later must find this item instead of saving a new image.
                    onToken: { try? store.rememberToken(avif: $0, item: id) })
            }
            DispatchQueue.main.async {
                guard session == self.session else { return }
                self.state.busy = false
                switch result {
                case .success(let representations):
                    self.finishPaste(representations, id: id, store: store)
                case .failure(let failure as TransformFailure):
                    self.model.record(failure, unseen: false)
                    self.state.failure = .init(error: failure, itemID: id)
                case .failure(let error):
                    self.state.notice = error.localizedDescription
                }
            }
        }
    }

    private func finishPaste(
        _ representations: [(NSPasteboard.PasteboardType, Data)], id: Int64, store: ItemStore
    ) {
        Paster.write(representations)
        do { try store.markPasted(id: id) } catch { state.notice = error.localizedDescription }

        guard Permissions.accessibilityAllowed else {
            state.notice = "Copied. To paste automatically, allow Accessibility in Settings."
            historyChanged()
            return
        }
        if state.pinned {
            closePreview()
            // Reordering without makeKey hands the keyboard back to the other app.
            panel.orderOut(nil)
            panel.orderFrontRegardless()
            historyChanged()
        } else {
            close()
        }
        if NSApp.isActive, !pasteIntoOwnWindow, let target = lastOtherApp, !target.isTerminated {
            NSApp.yieldActivation(to: target)
            target.activate()
            pressPaste(into: target)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Paster.pressPaste() }
        }
    }

    /// Presses ⌘V once `target` is the active app, or after a second of waiting for it.
    private func pressPaste(into target: NSRunningApplication, attempt: Int = 0) {
        if target.isActive || attempt >= 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Paster.pressPaste() }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.pressPaste(into: target, attempt: attempt + 1)
            }
        }
    }

    // MARK: Building the window

    private func makePanel() -> PopupPanel {
        table.addTableColumn(NSTableColumn(identifier: .init("item")))
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.allowsTypeSelect = false
        // A click below the last row must not drop the selection, the keys work on it.
        table.allowsEmptySelection = false
        table.focusRingType = .none
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.doubleAction = #selector(doubleClicked)
        table.onMouseDown = { [weak self] in
            self?.hidePasteMenu()
            self?.idShownBeforeClick = self?.preview.itemID
        }

        let scroll = OverlayScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        // Tells when the list is scrolled, to read the next piece of the history at its end.
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)

        searchField.placeholderString = "Search text"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchRow.addSubview(searchField)
        searchRow.isHidden = true
        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: searchRow.leadingAnchor, constant: 10),
            searchField.trailingAnchor.constraint(equalTo: searchRow.trailingAnchor, constant: -10),
            searchField.centerYAnchor.constraint(equalTo: searchRow.centerYAnchor),
        ])

        let top = host(TopBar(
            model: model, state: state, close: { [weak self] in self?.close() },
            pickColor: { [weak self] in
                guard let self else { return }
                // The picker covers the screen, an unpinned window has no use under it.
                if !state.pinned { close() }
                pickColor()
            },
            toggleSearch: { [weak self] in
                guard let self else { return }
                setSearching(!state.searching)
            }))
        banner = host(FailureBanner(
            state: state, pasteOriginal: { [weak self] in
                guard let self else { return }
                paste($0, transform: false, mode: lastPasteMode, colorFormat: lastColorFormat)
            },
            details: { [weak self] in self?.openSettings(.transformers) }))
        banner.isHidden = true
        let bottom = host(BottomBar(
            model: model, state: state, openSettings: { [weak self] in self?.openSettings(.general) }))

        let stack = NSStackView(views: [top, searchRow, banner, scroll, bottom])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fill
        for (view, height) in [(top, 38.0), (searchRow, 34), (banner, 92), (bottom, 38)] {
            view.heightAnchor.constraint(equalToConstant: height).isActive = true
        }
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }

        let panel = PopupPanel(content: stack, resizable: true)
        panel.minSize = NSSize(width: 360, height: 240)
        panel.delegate = self
        if let background = panel.contentView {
            let grip = ResizeGrip { [weak self] in self?.saveSize() }
            grip.translatesAutoresizingMaskIntoConstraints = false
            background.addSubview(grip)
            NSLayoutConstraint.activate([
                grip.widthAnchor.constraint(equalToConstant: ResizeGrip.size),
                grip.heightAnchor.constraint(equalToConstant: ResizeGrip.size),
                grip.trailingAnchor.constraint(equalTo: background.trailingAnchor),
                grip.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            ])
        }
        panel.onKey = { [weak self] in self?.handleKey($0) ?? false }
        return panel
    }

    private func host(_ view: some View) -> NSView {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        return host
    }
}

extension PopupController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { layout.height(items[row]) }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ItemRowView() }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let store = model.store else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? ItemCell ?? ItemCell()
        cell.identifier = identifier
        let id = items[row].id
        // A version shows no button of its own, the list is closed at its image.
        let owner = items[row].parentID ?? id
        cell.configure(
            items[row], layout: layout, store: store, loader: thumbnails,
            expanded: expanded.contains(id),
            onToggleVersions: { [weak self] in
                guard let self else { return }
                setVersionsShown(!expanded.contains(owner), of: owner)
            },
            onDelete: { [weak self] in self?.delete(id) })
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        selectionChanged()
    }
}

extension PopupController: NSSearchFieldDelegate {
    func controlTextDidChange(_ notification: Notification) { searchSoon() }
}

extension PopupController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) { closeUnlessPinned() }

    func windowDidEndLiveResize(_ notification: Notification) { saveSize() }

    private func saveSize() {
        model.config.popupWidth = panel.frame.width
        model.config.popupHeight = panel.frame.height
    }
}

/// Scroll bar over the content: with its own column the right margin of the rows would be
/// wider than the left one. Overridden, because AppKit resets the property to the style from
/// System Settings when the view enters a window.
private final class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }
}

private final class HistoryTable: NSTableView {
    /// Called before a click changes the selection.
    var onMouseDown: (() -> Void)?
    /// Where the last click hit the table, to know the section of the row.
    private(set) var clickPoint = NSPoint.zero

    override func mouseDown(with event: NSEvent) {
        clickPoint = convert(event.locationInWindow, from: nil)
        if event.clickCount == 1 { onMouseDown?() }
        super.mouseDown(with: event)
    }
}
