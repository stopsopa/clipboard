import AppKit
import Carbon.HIToolbox
import ClipboardCore

/// A small window with a picture, shown next to the mouse when a `cpavif_` text was
/// recognised as an image: a bar with the title and the close button, the picture below it.
/// It stays until it is closed (the x button or Esc), can be resized to look at details and
/// dragged around. It never takes the keyboard from the app the user
/// works in.
@MainActor final class FloatingImage: NSObject {
    private let imageView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var escapeMonitors: [Any] = []
    /// Bytes of the picture in the window, nil while it is closed.
    private var shown: Data?
    private lazy var panel = makePanel()

    var isVisible: Bool { panel.isVisible }
    /// Called with the new size when the user has resized the window.
    var onResize: ((CGSize) -> Void)?

    /// `remembered` is the size the user gave the window last time; without it the window
    /// fits the picture.
    func show(_ content: ClipContent, title: String, near point: NSPoint, size remembered: CGSize? = nil) {
        // The same picture is already on screen: it stays where the user has put it. The
        // selection is read again after every release of the mouse button, also the one
        // which ends dragging this window, and that moved the window back to the mouse.
        if panel.isVisible && shown == content.data { return }
        guard let image = NSImage(data: content.data) else { return }
        shown = content.data
        let width = CGFloat(max(1, content.width ?? 1)), height = CGFloat(max(1, content.height ?? 1))
        // One point per pixel at most, so enlarging the window shows the real detail.
        image.size = CGSize(width: width, height: height)
        imageView.image = image
        label.stringValue = "\(title)  \(Int(width)) × \(Int(height))"

        let scale = min(1, 640 / width, 480 / height)
        let fitted = CGSize(
            width: max(width * scale, panel.minSize.width - 16) + 16,
            height: max(height * scale, 40) + Self.barHeight + 16)
        let area = (NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main)?
            .visibleFrame ?? CGRect(origin: point, size: fitted)
        let wanted = remembered ?? fitted
        let size = CGSize(
            width: min(max(wanted.width, panel.minSize.width), area.width),
            height: min(max(wanted.height, panel.minSize.height), area.height))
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
        shown = nil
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

    /// Height of the bar above the picture, which holds the title and the close button.
    private static let barHeight: CGFloat = 30

    private func makePanel() -> PopupPanel {
        label.font = .systemFont(ofSize: 11)
        label.textColor = Palette.text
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
        closeButton.contentTintColor = Palette.icon
        closeButton.toolTip = "Close (Esc)"
        let grip = ResizeGrip { [weak self] in self?.resized() }

        // The same kind of bar as in the history window, so the buttons don't cover the picture.
        let bar = ColorView(Palette.header)
        let container = NSView()
        for view in [bar, imageView, grip] {
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
        }
        // Below the title and the button, so the button keeps its clicks.
        let handle = DragHandle()
        for view in [handle, label, closeButton] {
            view.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(view)
        }
        NSLayoutConstraint.activate([
            handle.topAnchor.constraint(equalTo: bar.topAnchor),
            handle.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            handle.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            handle.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: Self.barHeight),
            label.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            label.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),
            closeButton.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -6),
            closeButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 24),
            closeButton.heightAnchor.constraint(equalToConstant: 24),
            imageView.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -8),
            imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
            grip.widthAnchor.constraint(equalToConstant: ResizeGrip.size),
            grip.heightAnchor.constraint(equalToConstant: ResizeGrip.size),
            grip.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            grip.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        BackgroundCursor.allow()
        let panel = PopupPanel(content: container, resizable: true)
        panel.minSize = NSSize(width: 180, height: 110)
        panel.isMovableByWindowBackground = true
        panel.delegate = self
        return panel
    }

    private func resized() { onResize?(panel.frame.size) }
}

extension FloatingImage: NSWindowDelegate {
    /// Resizing by an edge of the window; the handle in the corner reports by itself.
    func windowDidEndLiveResize(_ notification: Notification) { resized() }
}

/// The bar of the window: shows the hand, so it is visible that the window can be dragged
/// by it. The window never has the keyboard, so cursor rects don't work in it and the
/// cursor is set by a tracking area (the same as in `ResizeGrip`).
private final class DragHandle: NSView {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { setCursor(event) }

    override func mouseEntered(with event: NSEvent) { setCursor(event) }

    override func mouseMoved(with event: NSEvent) { setCursor(event) }

    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }

    /// The arrow over the close button, which lies above this view.
    private func setCursor(_ event: NSEvent) {
        let overButton = window?.contentView?.hitTest(event.locationInWindow) is NSButton
        (overButton ? NSCursor.arrow : NSCursor.openHand).set()
    }
}

// Private calls of the window server, exported by CoreGraphics. No public replacement exists.
@_silgen_name("_CGSDefaultConnection") private func CGSDefaultConnection() -> Int32
@_silgen_name("CGSSetConnectionProperty") @discardableResult
private func CGSSetConnectionProperty(_ connection: Int32, _ target: Int32, _ key: CFString, _ value: CFTypeRef) -> Int32

/// macOS lets only the active app change the mouse cursor. This app is never the active one
/// while the picture is shown (the window must not take the keyboard), so `NSCursor.set` of
/// the bar and of the resize handle was ignored. The property below lifts that limit for
/// this app; it is what screenshot and overlay tools use for the same reason.
enum BackgroundCursor {
    private static var allowed = false

    @MainActor static func allow() {
        guard !allowed else { return }
        allowed = true
        let connection = CGSDefaultConnection()
        CGSSetConnectionProperty(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }
}
