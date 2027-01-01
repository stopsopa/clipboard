import AppKit

/// A handle of the text which is being written. A view of its own and not drawn by the canvas,
/// because a click on the canvas takes the keyboard from the text field, which ends the writing.
/// This view never takes the keyboard, so the box can be changed between two letters.
final class TextHandleView: NSView {
    static let side: CGFloat = 16
    /// Both get the place of the mouse in the window.
    private let onPress: (CGPoint) -> Void
    private let onDrag: (CGPoint) -> Void

    init(onPress: @escaping (CGPoint) -> Void, onDrag: @escaping (CGPoint) -> Void) {
        self.onPress = onPress
        self.onDrag = onDrag
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func draw(_ dirtyRect: NSRect) {
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 3, dy: 3))
        NSColor.white.setFill()
        dot.fill()
        dot.lineWidth = 1.5
        NSColor.controlAccentColor.setStroke()
        dot.stroke()
    }

    override func mouseDown(with event: NSEvent) { onPress(event.locationInWindow) }
    override func mouseDragged(with event: NSEvent) { onDrag(event.locationInWindow) }
}
