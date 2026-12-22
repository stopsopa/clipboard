import AppKit
import ClipboardCore

/// Shows the complete text or a large image. Never takes the keyboard from the popup.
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
            : NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: NSColor.labelColor,
            ])
        textView.textStorage?.setAttributedString(content)
        textView.scroll(.zero)
    }

    var isVisible: Bool { itemID != nil }

    @objc func close() {
        itemID = nil
        text = nil
        panel.orderOut(nil)
    }

    /// Placed beside the popup, so the list stays usable, or centered when there is no room.
    func show(_ content: ClipContent, id: Int64, beside popup: NSRect, on screen: NSScreen) {
        let area = Self.area(beside: popup, in: screen.visibleFrame)
        let view: NSView, size: CGSize
        if let text = content.text {
            size = CGSize(width: min(900, area.width), height: min(700, area.height))
            view = textArea(text, mime: content.mime)
        } else {
            self.text = nil
            let width = CGFloat(max(1, content.width ?? 1)), height = CGFloat(max(1, content.height ?? 1))
            let scale = min(1, area.width / width, area.height / height)
            size = CGSize(width: max(240, width * scale), height: max(160, height * scale))
            let imageView = NSImageView()
            imageView.image = NSImage(data: content.data)
            imageView.imageScaling = .scaleProportionallyDown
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
        addCloseButton()

        let x = if area.maxX <= popup.minX { area.maxX - size.width }
            else if area.minX >= popup.maxX { area.minX }
            else { area.midX - size.width / 2 }
        let y = min(max(popup.maxY - size.height, area.minY), area.maxY - size.height)
        panel.setFrame(CGRect(origin: CGPoint(x: x, y: y), size: size), display: true)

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

    private func addCloseButton() {
        let image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close preview")!
        let button = NSButton(image: image, target: self, action: #selector(close))
        button.isBordered = false
        button.toolTip = "Close preview"
        button.frame = NSRect(x: container.bounds.maxX - 34, y: container.bounds.maxY - 34, width: 28, height: 28)
        button.autoresizingMask = [.minXMargin, .minYMargin]
        container.addSubview(button)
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
        tabs.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(tabs)
        let type = NSTextField(labelWithString: mime)
        type.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        type.textColor = .secondaryLabelColor
        type.lineBreakMode = .byTruncatingTail
        type.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        type.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(type)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: area.topAnchor),
            bar.leadingAnchor.constraint(equalTo: area.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 36),
            tabs.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            tabs.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            // Ends before the close button, which sits in the right corner of the bar.
            type.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -42),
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
