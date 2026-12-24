import AppKit

/// The "x" at the right side of a history row. The first click turns it into "Delete?", the
/// second one deletes, so a slip of the mouse next to a row doesn't lose anything.
/// Moving the mouse away cancels.
final class DeleteButton: NSView {
    static let idleWidth: CGFloat = 24
    /// The question shown after the first click, e.g. when more than the row itself goes.
    var question = "Delete?" {
        didSet {
            needsDisplay = true
            describeState()
        }
    }

    private var title: NSAttributedString {
        NSAttributedString(string: question, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white,
        ])
    }
    private static let height: CGFloat = 22

    private enum State { case idle, hovered, confirming }

    var onDelete: (() -> Void)?
    private var state = State.idle { didSet { if state != oldValue { stateChanged() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        toolTip = "Delete"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Delete")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func reset() { state = .idle }

    /// Stays at the right edge of the row and grows to the left when asking.
    func place(in row: NSRect) {
        let width = state == .confirming ? ceil(title.size().width) + 20 : Self.idleWidth
        frame = NSRect(
            x: row.maxX - RowLayout.margin - 5 - width, y: row.midY - Self.height / 2, width: width, height: Self.height)
    }

    private func stateChanged() {
        if let superview { place(in: superview.bounds) }
        needsDisplay = true
        describeState()
    }

    /// What VoiceOver reads: the question while the button asks, as the screen shows it.
    private func describeState() {
        setAccessibilityLabel(state == .confirming ? question : "Delete")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func mouseEntered(with event: NSEvent) { if state == .idle { state = .hovered } }
    override func mouseExited(with event: NSEvent) { state = .idle }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Not passed on, otherwise the table would treat it as a click on the row.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if state == .confirming { onDelete?() } else { state = .confirming }
    }

    /// The same two steps as with the mouse: the first press asks, the second one deletes.
    /// No mouse leaves the button here, so the question stays until the row is reused
    /// (`reset`, called by `ItemCell.configure`).
    override func accessibilityPerformPress() -> Bool {
        if state == .confirming { onDelete?() } else { state = .confirming }
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
        switch state {
        case .idle:
            drawSymbol(Palette.faintIcon)
        case .hovered:
            NSColor.labelColor.withAlphaComponent(0.14).setFill()
            background.fill()
            drawSymbol(.labelColor)
        case .confirming:
            NSColor.systemRed.setFill()
            background.fill()
            let text = title
            let size = text.size()
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
        }
    }

    private func drawSymbol(_ color: NSColor) {
        let path = NSBezierPath()
        path.lineWidth = 1.5
        path.lineCapStyle = .round
        let box = NSRect(x: bounds.midX - 4, y: bounds.midY - 4, width: 8, height: 8)
        path.move(to: NSPoint(x: box.minX, y: box.minY))
        path.line(to: NSPoint(x: box.maxX, y: box.maxY))
        path.move(to: NSPoint(x: box.minX, y: box.maxY))
        path.line(to: NSPoint(x: box.maxX, y: box.minY))
        color.setStroke()
        path.stroke()
    }
}
