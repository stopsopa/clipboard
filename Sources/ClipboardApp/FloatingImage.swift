import AppKit
import Carbon.HIToolbox
import ClipboardCore

/// A small window with a picture, shown next to the mouse when a `cpavif_` text was
/// recognised as an image. It stays until it is closed (the x button or Esc), can be resized
/// to look at details and dragged around. It never takes the keyboard from the app the user
/// works in.
@MainActor final class FloatingImage: NSObject {
    private let imageView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var escapeMonitors: [Any] = []
    private lazy var panel = makePanel()

    var isVisible: Bool { panel.isVisible }

    func show(_ content: ClipContent, title: String, near point: NSPoint) {
        guard let image = NSImage(data: content.data) else { return }
        let width = CGFloat(max(1, content.width ?? 1)), height = CGFloat(max(1, content.height ?? 1))
        // One point per pixel at most, so enlarging the window shows the real detail.
        image.size = CGSize(width: width, height: height)
        imageView.image = image
        label.stringValue = "\(title)  \(Int(width)) × \(Int(height))"

        let scale = min(1, 320 / width, 240 / height)
        let size = CGSize(
            width: max(width * scale, panel.minSize.width - 16) + 16,
            height: max(height * scale, 40) + 44)
        let area = (NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main)?
            .visibleFrame ?? CGRect(origin: point, size: size)
        panel.setFrame(CGRect(
            x: min(max(point.x + 16, area.minX), area.maxX - size.width),
            y: min(max(point.y - size.height - 16, area.minY), area.maxY - size.height),
            width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        watchEscape()
    }

    @objc func close() {
        panel.orderOut(nil)
        imageView.image = nil
        escapeMonitors.forEach(NSEvent.removeMonitor)
        escapeMonitors = []
    }

    /// The window is not the key window, so Esc is watched wherever it is pressed. In other
    /// apps that needs the Accessibility permission, and the key still reaches that app.
    private func watchEscape() {
        guard escapeMonitors.isEmpty else { return }
        let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if Int(event.keyCode) == kVK_Escape { MainActor.assumeIsolated { self?.close() } }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard Int(event.keyCode) == kVK_Escape, let self else { return event }
            let closed = MainActor.assumeIsolated { () -> Bool in
                guard self.isVisible else { return false }
                self.close()
                return true
            }
            return closed ? nil : event
        }
        escapeMonitors = [global, local].compactMap { $0 }
    }

    private func makePanel() -> PopupPanel {
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingMiddle
        imageView.imageScaling = .scaleProportionallyUpOrDown
        // Lets the window get smaller and larger than the picture.
        for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            imageView.setContentCompressionResistancePriority(.defaultLow, for: axis)
            imageView.setContentHuggingPriority(.defaultLow, for: axis)
        }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let closeButton = NSButton(
            image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Close")!,
            target: self, action: #selector(close))
        closeButton.isBordered = false
        closeButton.toolTip = "Close (Esc)"
        let grip = ResizeGrip {}

        let container = NSView()
        for view in [imageView, label, closeButton, grip] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            imageView.bottomAnchor.constraint(equalTo: label.topAnchor, constant: -6),
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            closeButton.topAnchor.constraint(equalTo: container.topAnchor, constant: 4),
            closeButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 4),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),
            grip.widthAnchor.constraint(equalToConstant: ResizeGrip.size),
            grip.heightAnchor.constraint(equalToConstant: ResizeGrip.size),
            grip.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            grip.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        let panel = PopupPanel(content: container, resizable: true)
        panel.minSize = NSSize(width: 180, height: 110)
        panel.isMovableByWindowBackground = true
        return panel
    }
}
