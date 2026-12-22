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

    var isVisible: Bool { itemID != nil }

    @objc func close() {
        itemID = nil
        panel.orderOut(nil)
    }

    /// Placed beside the popup, so the list stays usable, or centered when there is no room.
    func show(_ content: ClipContent, id: Int64, beside popup: NSRect, on screen: NSScreen) {
        let area = Self.area(beside: popup, in: screen.visibleFrame)
        let view: NSView, size: CGSize
        if let text = content.text {
            size = CGSize(width: min(900, area.width), height: min(700, area.height))
            view = textView(text)
        } else {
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

    private func textView(_ text: String) -> NSView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.drawsBackground = false
            view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            view.textColor = .labelColor
            view.textContainerInset = NSSize(width: 12, height: 12)
            view.string = text
        }
        return scroll
    }
}
