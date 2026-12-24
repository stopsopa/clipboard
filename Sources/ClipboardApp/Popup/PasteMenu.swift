import AppKit

/// How an image from the history is handed to the other app.
enum ImagePasteMode: Int, CaseIterable {
    /// The picture itself.
    case image
    /// The image is written to a temporary file and its path is pasted as text.
    case file
    /// The image as "cpavif_..." text (see CpavifToken).
    case text

    var label: String {
        switch self {
        case .image: "Image"
        case .file: "Path to a temporary file"
        case .text: "Text (cpavif_…)"
        }
    }
}

/// The small list shown over the popup when an image or a colour is about to be pasted:
/// ↑ ↓ choose, ↩ pastes, 1 2 3 pick at once, ⎋ cancels. It always starts at the first row
/// ("Image", or the first notation of a colour), so ↩ ↩ pastes a picture. The keys arrive
/// through `PopupController.handleKey`, the view only draws and takes the mouse.
/// The rows are plain texts given to `show`: the controller knows what each of them means.
final class PasteMenu: NSView {
    private static let rowHeight: CGFloat = 26
    private static let titleHeight: CGFloat = 24

    /// Gets the number of the chosen row.
    var onChoose: ((Int) -> Void)?
    private(set) var rows: [String] = []
    private var title = ""
    private(set) var selected = 0 { didSet { needsDisplay = true } }

    /// The size for the rows given to `show`.
    var size: NSSize {
        NSSize(width: 240, height: Self.titleHeight + CGFloat(rows.count) * Self.rowHeight + 6)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    /// New content, with the first row selected.
    func show(title: String, rows: [String]) {
        self.title = title
        self.rows = rows
        selected = 0
        setAccessibilityLabel(title)
        needsDisplay = true
    }

    /// Goes around at the ends.
    func move(by step: Int) {
        guard !rows.isEmpty else { return }
        selected = (selected + step + rows.count) % rows.count
    }

    private func row(at point: NSPoint) -> Int? {
        let row = Int(floor((point.y - Self.titleHeight) / Self.rowHeight))
        return point.y >= Self.titleHeight && rows.indices.contains(row) ? row : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        if let row = row(at: convert(event.locationInWindow, from: nil)) { selected = row }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Not passed on, otherwise the window would be dragged or the list below clicked.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if let row = row(at: convert(event.locationInWindow, from: nil)) { onChoose?(row) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.setFill()
        background.fill()
        NSColor.separatorColor.setStroke()
        background.stroke()

        (title as NSString).draw(at: NSPoint(x: 12, y: 6), withAttributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        for (index, label) in rows.enumerated() {
            let row = NSRect(
                x: 4, y: Self.titleHeight + CGFloat(index) * Self.rowHeight,
                width: bounds.width - 8, height: Self.rowHeight)
            let chosen = index == selected
            if chosen {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5).fill()
            }
            let color = chosen ? NSColor.white : NSColor.labelColor
            (label as NSString).draw(at: NSPoint(x: row.minX + 8, y: row.minY + 5), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: color,
            ])
            // The key which picks the row at once. Only the digits 1 ... 9 exist.
            guard index < 9 else { continue }
            ("\(index + 1)" as NSString).draw(at: NSPoint(x: row.maxX - 16, y: row.minY + 6), withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: chosen ? NSColor.white.withAlphaComponent(0.8) : NSColor.tertiaryLabelColor,
            ])
        }
    }
}
