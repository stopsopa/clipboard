import AppKit
import ClipboardCore

/// A small picture shown for a moment next to the mouse, without taking the keyboard.
/// Tells the user that a `cpavif_` text was recognised as an image.
@MainActor final class ImageToast {
    private let imageView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var hiding: DispatchWorkItem?
    private lazy var panel: PopupPanel = {
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        imageView.imageScaling = .scaleProportionallyUpOrDown
        let stack = NSStackView(views: [imageView, label])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        let panel = PopupPanel(content: stack, resizable: false)
        panel.ignoresMouseEvents = true
        return panel
    }()

    func show(_ content: ClipContent, title: String, near point: NSPoint) {
        guard let image = NSImage(data: content.data) else { return }
        let width = CGFloat(max(1, content.width ?? 1)), height = CGFloat(max(1, content.height ?? 1))
        let scale = min(1, 320 / width, 240 / height)
        let picture = CGSize(width: max(24, width * scale), height: max(24, height * scale))
        image.size = picture
        imageView.image = image
        label.stringValue = "\(title)  \(Int(width)) × \(Int(height))"

        let size = CGSize(width: max(picture.width, 150) + 16, height: picture.height + 44)
        let area = (NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main)?
            .visibleFrame ?? CGRect(origin: point, size: size)
        panel.setFrame(CGRect(
            x: min(max(point.x + 16, area.minX), area.maxX - size.width),
            y: min(max(point.y - size.height - 16, area.minY), area.maxY - size.height),
            width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()

        hiding?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hiding = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }
}
