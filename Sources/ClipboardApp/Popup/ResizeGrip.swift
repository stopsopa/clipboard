import AppKit

/// Handle in the bottom right corner of the popup. The popup has no title bar or frame, so
/// its own resize edges are only a few points wide and hard to catch with the mouse.
final class ResizeGrip: NSView {
    static let size: CGFloat = 24

    private let onEnd: () -> Void
    private var start: (mouse: NSPoint, frame: NSRect)?

    /// `onEnd` is called when the mouse button is released.
    init(onEnd: @escaping () -> Void) {
        self.onEnd = onEnd
        super.init(frame: .zero)
        toolTip = "Drag to resize"
        setAccessibilityElement(true)
        setAccessibilityRole(.growArea)
        setAccessibilityLabel("Resize")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private static let cursor = NSCursor.frameResize(position: .bottomRight, directions: .all)

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: Self.cursor)
    }

    // Cursor rects work only in the key window. The preview never takes the keyboard, so
    // there the cursor is set by a tracking area, which also works in a window without it.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self))
    }

    override func cursorUpdate(with event: NSEvent) { Self.cursor.set() }

    override func mouseEntered(with event: NSEvent) { Self.cursor.set() }

    override func mouseMoved(with event: NSEvent) { Self.cursor.set() }

    override func mouseExited(with event: NSEvent) {
        // Not while resizing, when the mouse runs ahead of the corner.
        if start == nil { NSCursor.arrow.set() }
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        // Kept away from the very corner, which is rounded.
        for length in [5.0, 9.5, 14.0] {
            path.move(to: NSPoint(x: bounds.maxX - 6 - length, y: 6))
            path.line(to: NSPoint(x: bounds.maxX - 6, y: 6 + length))
        }
        NSColor.secondaryLabelColor.setStroke()
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        start = (NSEvent.mouseLocation, window.frame)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let window else { return }
        let mouse = NSEvent.mouseLocation
        let moved = CGSize(width: mouse.x - start.mouse.x, height: mouse.y - start.mouse.y)
        window.setFrame(Self.resize(start.frame, by: moved, minimum: window.minSize), display: true)
    }

    override func mouseUp(with event: NSEvent) {
        if start != nil { onEnd() }
        start = nil
    }

    /// The top left corner stays in place. Screen coordinates grow upwards.
    static func resize(_ frame: NSRect, by moved: CGSize, minimum: CGSize) -> NSRect {
        let width = max(minimum.width, frame.width + moved.width)
        let height = max(minimum.height, frame.height - moved.height)
        return NSRect(x: frame.minX, y: frame.maxY - height, width: width, height: height)
    }
}
