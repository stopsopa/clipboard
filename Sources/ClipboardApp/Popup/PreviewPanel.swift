import AppKit
import ClipboardCore

/// A part of the preview that moves the whole window when dragged.
private final class DragHandle: NSView {
    var onDrag: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        onDrag?()
        window?.performDrag(with: event)
    }
}

/// Shows the complete text or a large image. Never takes the keyboard from the popup.
///
/// The window is moved by dragging the bar of a text or the image itself. The pin makes it
/// stay: the popup then lets go of it and opens the next preview in a new window, so any
/// number of pinned previews can be left on the screen, each until its own button closes it.
/// The grip in the bottom right corner resizes it, the same way as the history window.
@MainActor final class PreviewPanel: NSObject {
    private let container = NSView()
    private lazy var panel = PopupPanel(content: container, resizable: false)
    /// The narrowest space next to the popup that is still worth using.
    private static let minSideWidth: CGFloat = 420
    private static let gap: CGFloat = 8

    /// The item on display, nil when closed.
    private(set) var itemID: Int64?

    /// A text has two tabs: as it is, and rendered as Markdown. The choice stays for the next text.
    var showsMarkdown = false
    /// Called when the user has switched the tab.
    var onTabChange: ((Bool) -> Void)?
    /// True while a text is on display, so there are tabs to switch.
    var hasTabs: Bool { isVisible && text != nil }
    private var text: String?
    private weak var textView: NSTextView?
    private lazy var tabs: NSSegmentedControl = {
        let control = NSSegmentedControl(
            labels: ["Text", "Markdown"], trackingMode: .selectOne, target: self, action: #selector(tabClicked))
        control.controlSize = .small
        control.toolTip = "Switch with the Tab key"
        return control
    }()

    /// The Tab key of the history window.
    func toggleTab() {
        guard hasTabs else { return }
        setMarkdown(!showsMarkdown)
    }

    @objc private func tabClicked() { setMarkdown(tabs.selectedSegment == 1) }

    private func setMarkdown(_ on: Bool) {
        showsMarkdown = on
        showText()
        onTabChange?(on)
    }

    private func showText() {
        guard let textView, let text else { return }
        tabs.selectedSegment = showsMarkdown ? 1 : 0
        let content = showsMarkdown
            ? MarkdownRenderer.render(text, fontSize: 14)
            : NSAttributedString(string: Self.plain(text), attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.labelColor,
            ])
        textView.textStorage?.setAttributedString(content)
        textView.scroll(.zero)
    }

    /// The text for the "Text" tab: a very long one is cut at the same length as for Markdown,
    /// to keep the preview quick, with a last line which says so. Pasting gives the whole text.
    private static func plain(_ text: String) -> String {
        let limit = MarkdownRenderer.maxLength
        // Counted in UTF-16 units, which is much quicker than counting characters.
        guard text.utf16.count > limit else { return text }
        return String(text.prefix(limit)) + "\n\n… the preview ends here, the text is longer."
    }

    var isVisible: Bool { itemID != nil }

    /// True after the pin was clicked: the window stays until its own button closes it.
    private(set) var pinned = false
    /// Called when the user has pinned the window, the popup must not reuse it from then on.
    var onPin: (() -> Void)?
    /// Called when a pinned window was closed.
    var onClose: (() -> Void)?
    private weak var pinButton: NSButton?
    /// True after the user dragged the window, so the next item is shown in the same place.
    private var moved = false
    /// True after the user resized the window, so the next text is shown at the same size.
    private var resized = false
    private static let minSize = CGSize(width: 240, height: 160)

    @objc func close() {
        itemID = nil
        text = nil
        moved = false
        resized = false
        panel.orderOut(nil)
        if pinned {
            pinned = false
            onClose?()
        }
    }

    /// The second click on the pin closes the window, as nothing else would ever close it.
    @objc private func togglePin() {
        if pinned { return close() }
        pinned = true
        showPinState()
        onPin?()
    }

    private func showPinState() {
        pinButton?.image = NSImage(
            systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: pinned ? "Unpin" : "Pin")
        pinButton?.contentTintColor = pinned ? .controlAccentColor : nil
        pinButton?.toolTip = pinned ? "Unpin and close" : "Keep this preview on the screen"
    }

    private func dragHandle() -> DragHandle {
        let handle = DragHandle()
        handle.onDrag = { [weak self] in self?.moved = true }
        return handle
    }

    /// Placed beside the popup, so the list stays usable, or centered when there is no room.
    func show(_ content: ClipContent, id: Int64, beside popup: NSRect, on screen: NSScreen) {
        let area = Self.area(beside: popup, in: screen.visibleFrame)
        let view: NSView, size: CGSize
        if let text = content.text {
            size = resized && isVisible
                ? panel.frame.size : CGSize(width: min(900, area.width), height: min(700, area.height))
            view = textArea(text, mime: content.mime)
        } else {
            self.text = nil
            let width = CGFloat(max(1, content.width ?? 1)), height = CGFloat(max(1, content.height ?? 1))
            let scale = min(1, area.width / width, area.height / height)
            let fitted = CGSize(width: width * scale, height: height * scale)
            size = CGSize(
                width: max(Self.minSize.width, fitted.width), height: max(Self.minSize.height, fitted.height))
            let imageView = NSImageView()
            imageView.image = NSImage(data: content.data)
            // Grows with the window when it is resized. An image smaller than the smallest
            // window is not blown up to fill it.
            imageView.imageScaling = size == fitted ? .scaleProportionallyUpOrDown : .scaleProportionallyDown
            imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
            view = imageView
            // Shows pixels one to one instead of using the resolution stored in the file.
            imageView.image?.size = CGSize(width: width * scale, height: height * scale)
        }

        container.subviews.forEach { $0.removeFromSuperview() }
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        if content.text == nil {
            // An image has no bar, so the whole image moves the window.
            let handle = dragHandle()
            handle.frame = container.bounds
            handle.autoresizingMask = [.width, .height]
            container.addSubview(handle)
        }
        addButtons()
        addResizeGrip()

        let x = if area.maxX <= popup.minX { area.maxX - size.width }
            else if area.minX >= popup.maxX { area.minX }
            else { area.midX - size.width / 2 }
        let y = min(max(popup.maxY - size.height, area.minY), area.maxY - size.height)
        var origin = CGPoint(x: x, y: y)
        if moved && isVisible {
            // Stays where the user dragged it: the same top left corner, kept on the screen.
            let visible = screen.visibleFrame, old = panel.frame
            origin = CGPoint(
                x: max(visible.minX, min(old.minX, visible.maxX - size.width)),
                y: max(visible.minY, min(old.maxY, visible.maxY) - size.height))
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)

        // Where the preview covers the list, the second click of a double click must still
        // reach the row below it.
        if itemID == nil {
            panel.ignoresMouseEvents = true
            DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval) { [weak self] in
                self?.panel.ignoresMouseEvents = false
            }
        }
        itemID = id
        panel.orderFrontRegardless()
    }

    /// The wider free side of the popup, or most of the screen when both are too narrow.
    static func area(beside popup: NSRect, in screen: NSRect) -> NSRect {
        let left = popup.minX - screen.minX - 2 * gap
        let right = screen.maxX - popup.maxX - 2 * gap
        guard max(left, right) >= minSideWidth else {
            return screen.insetBy(dx: screen.width * 0.1, dy: screen.height * 0.1)
        }
        return NSRect(
            x: right >= left ? popup.maxX + gap : screen.minX + gap, y: screen.minY + gap,
            width: max(left, right), height: screen.height - 2 * gap)
    }

    private func addResizeGrip() {
        panel.minSize = Self.minSize
        // A resized window is also kept in its place, as its top left corner is what stays.
        let grip = ResizeGrip { [weak self] in
            self?.resized = true
            self?.moved = true
        }
        grip.frame = NSRect(
            x: container.bounds.maxX - ResizeGrip.size, y: 0, width: ResizeGrip.size, height: ResizeGrip.size)
        grip.autoresizingMask = [.minXMargin, .maxYMargin]
        container.addSubview(grip)
    }

    /// The pin and, right of it, the close button in the top right corner.
    private func addButtons() {
        let image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close preview")!
        let button = NSButton(image: image, target: self, action: #selector(close))
        button.toolTip = "Close preview"
        let pin = NSButton(title: "", target: self, action: #selector(togglePin))
        pin.imagePosition = .imageOnly
        pinButton = pin
        showPinState()
        for (index, button) in [button, pin].enumerated() {
            button.isBordered = false
            button.frame = NSRect(
                x: container.bounds.maxX - 34 - CGFloat(index) * 28, y: container.bounds.maxY - 34,
                width: 28, height: 28)
            button.autoresizingMask = [.minXMargin, .minYMargin]
            container.addSubview(button)
        }
    }

    /// A bar with the tabs on the left and the MIME type on the right, and the text below it.
    private func textArea(_ text: String, mime: String) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.drawsBackground = false
            view.textContainerInset = NSSize(width: 12, height: 12)
            textView = view
        }
        self.text = text

        let bar = ColorView(Palette.header)
        let area = NSView()
        for view in [bar, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            area.addSubview(view)
        }
        let type = NSTextField(labelWithString: mime)
        type.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        type.textColor = .secondaryLabelColor
        type.lineBreakMode = .byTruncatingTail
        type.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        type.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(type)
        // The bar moves the window. The handle lies over the label, but under the tabs.
        let handle = dragHandle()
        handle.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(handle)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(tabs)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: area.topAnchor),
            bar.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 36),
            tabs.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            tabs.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            handle.topAnchor.constraint(equalTo: bar.topAnchor),
            handle.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            handle.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            handle.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            // Ends before the pin and the close button, which sit in the right corner of the bar.
            type.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -70),
            type.leadingAnchor.constraint(greaterThanOrEqualTo: tabs.trailingAnchor, constant: 10),
            type.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: area.bottomAnchor),
        ])
        showText()
        return area
    }
}
