import AppKit

/// In the row of an image which has versions made in the editor: shows how many, and opens
/// or closes their list (the same as the → and ← keys).
final class VersionsButton: NSView {
    static let width: CGFloat = 44
    private static let height: CGFloat = 22

    var onToggle: (() -> Void)?
    private var count = 0
    private var expanded = false
    private var hovered = false { didSet { needsDisplay = true } }

    func configure(count: Int, expanded: Bool) {
        self.count = count
        self.expanded = expanded
        isHidden = count == 0
        hovered = false
        toolTip = expanded ? "Hide versions (←)" : "Show versions (→)"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(count) versions, \(expanded ? "shown" : "hidden")")
        needsDisplay = true
    }

    /// Left of the delete button.
    func place(in row: NSRect) {
        frame = NSRect(
            x: row.maxX - RowLayout.margin - 5 - DeleteButton.idleWidth - 4 - Self.width,
            y: row.midY - Self.height / 2, width: Self.width, height: Self.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Not passed on, otherwise the table would treat it as a click on the row.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onToggle?() }
    }

    override func accessibilityPerformPress() -> Bool {
        onToggle?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered {
            NSColor.labelColor.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
        let text = NSAttributedString(string: "\(expanded ? "▾" : "▸") \(count)", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: hovered ? NSColor.labelColor : Palette.icon,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}
