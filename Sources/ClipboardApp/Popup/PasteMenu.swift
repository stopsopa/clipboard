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

/// The small list shown over the popup when an image is about to be pasted: ↑ ↓ choose,
/// ↩ pastes, 1 2 3 pick at once, ⎋ cancels. It always starts at "Image", so ↩ ↩ pastes a
/// picture. The keys arrive through `PopupController.handleKey`, the view only draws and
/// takes the mouse.
final class PasteMenu: NSView {
    private static let rowHeight: CGFloat = 26
    private static let titleHeight: CGFloat = 24
    static let size = NSSize(
        width: 240, height: titleHeight + CGFloat(ImagePasteMode.allCases.count) * rowHeight + 6)

    var onChoose: ((ImagePasteMode) -> Void)?
    private(set) var selected = ImagePasteMode.image { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)
        setAccessibilityLabel("Paste image as")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    func reset() { selected = .image }

    /// Goes around at the ends.
    func move(by step: Int) {
        let all = ImagePasteMode.allCases
        selected = all[(selected.rawValue + step + all.count) % all.count]
    }

    private func mode(at point: NSPoint) -> ImagePasteMode? {
        let row = Int(floor((point.y - Self.titleHeight) / Self.rowHeight))
        return point.y >= Self.titleHeight ? ImagePasteMode(rawValue: row) : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        if let mode = mode(at: convert(event.locationInWindow, from: nil)) { selected = mode }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Not passed on, otherwise the window would be dragged or the list below clicked.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        if let mode = mode(at: convert(event.locationInWindow, from: nil)) { onChoose?(mode) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        NSColor.windowBackgroundColor.setFill()
        background.fill()
        NSColor.separatorColor.setStroke()
        background.stroke()

        ("Paste image as" as NSString).draw(at: NSPoint(x: 12, y: 6), withAttributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor,
        ])
        for mode in ImagePasteMode.allCases {
            let row = NSRect(
                x: 4, y: Self.titleHeight + CGFloat(mode.rawValue) * Self.rowHeight,
                width: bounds.width - 8, height: Self.rowHeight)
            let chosen = mode == selected
            if chosen {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5).fill()
            }
            let color = chosen ? NSColor.white : NSColor.labelColor
            (mode.label as NSString).draw(at: NSPoint(x: row.minX + 8, y: row.minY + 5), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: color,
            ])
            // The key which picks the row at once.
            ("\(mode.rawValue + 1)" as NSString).draw(at: NSPoint(x: row.maxX - 16, y: row.minY + 6), withAttributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: chosen ? NSColor.white.withAlphaComponent(0.8) : NSColor.tertiaryLabelColor,
            ])
        }
    }
}
