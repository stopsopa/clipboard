import AppKit
import ClipboardCore

/// Shows the complete text or a large image. Never takes the keyboard from the popup.
@MainActor final class PreviewPanel {
    private let container = NSView()
    private lazy var panel = PopupPanel(content: container, resizable: false)

    var isVisible: Bool { panel.isVisible }

    func close() { panel.orderOut(nil) }

    func show(_ content: ClipContent, on screen: NSScreen) {
        let area = screen.visibleFrame
        let limit = CGSize(width: area.width * 0.8, height: area.height * 0.8)
        let view: NSView, size: CGSize
        if let text = content.text {
            size = CGSize(width: min(900, limit.width), height: min(700, limit.height))
            view = textView(text, size: size)
        } else {
            let width = CGFloat(max(1, content.width ?? 1)), height = CGFloat(max(1, content.height ?? 1))
            let scale = min(1, limit.width / width, limit.height / height)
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
        panel.setFrame(
            CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                   width: size.width, height: size.height),
            display: true)
        panel.orderFrontRegardless()
    }

    private func textView(_ text: String, size: CGSize) -> NSView {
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
