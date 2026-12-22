import AppKit
import Carbon.HIToolbox
import ClipboardCore
import Combine

/// The drawing area of the editor: shows the image with the shapes over it and turns the
/// mouse into shapes, moves and the crop frame. All state lives in `EditorModel`.
final class CanvasView: NSView, NSTextFieldDelegate {
    private enum Drag {
        case none
        case create(UUID)
        case move(UUID, last: CGPoint, started: Bool)
        case endpoint(UUID, isStart: Bool, started: Bool)
        case crop(CropHandle, from: CGRect, at: CGPoint)
    }

    private let model: EditorModel
    private var subscription: AnyCancellable?
    private var drag = Drag.none
    private var textField: NSTextField?
    private var textOrigin = CGPoint.zero
    /// The text shape taken out of the model while it is edited.
    private var editedShape: Annotation?

    private static let margin: CGFloat = 24
    private static let checker: NSColor = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor(white: 0.82, alpha: 1).setFill()
            rect.fill()
            NSColor(white: 0.95, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 8, height: 8).fill()
            NSRect(x: 8, y: 8, width: 8, height: 8).fill()
            return true
        }
        return NSColor(patternImage: image)
    }()

    init(model: EditorModel) {
        self.model = model
        super.init(frame: .zero)
        subscription = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.needsDisplay = true
                self.window?.invalidateCursorRects(for: self)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: model.tool == .select ? .arrow : .crosshair)
    }

    // MARK: Geometry: points of the view <-> pixels of the image

    private var zoom: CGFloat {
        let visible = model.visible
        return max(0.01, min(
            (bounds.width - 2 * Self.margin) / visible.width,
            (bounds.height - 2 * Self.margin) / visible.height, 8))
    }

    /// Where the kept part of the image is drawn.
    private var displayRect: CGRect {
        let visible = model.visible, zoom = zoom
        let size = CGSize(width: visible.width * zoom, height: visible.height * zoom)
        return CGRect(
            x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
            width: size.width, height: size.height)
    }

    private func toImage(_ point: CGPoint) -> CGPoint {
        let frame = displayRect, visible = model.visible, zoom = zoom
        return CGPoint(
            x: visible.minX + (point.x - frame.minX) / zoom, y: visible.minY + (point.y - frame.minY) / zoom)
    }

    func toView(_ point: CGPoint) -> CGPoint {
        let frame = displayRect, visible = model.visible, zoom = zoom
        return CGPoint(
            x: frame.minX + (point.x - visible.minX) * zoom, y: frame.minY + (point.y - visible.minY) * zoom)
    }

    private func toView(_ rect: CGRect) -> CGRect {
        CGRect(origin: toView(rect.origin), size: CGSize(width: rect.width * zoom, height: rect.height * zoom))
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        toImage(convert(event.locationInWindow, from: nil))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let frame = displayRect
        Self.checker.setFill()
        frame.fill()

        if model.showsEncoded, let result = model.encoded?.image {
            draw(result, in: frame, context)
            return
        }

        context.saveGState()
        context.clip(to: frame)
        draw(model.image, in: toView(model.full), context)
        let visible = model.visible, zoom = zoom
        context.translateBy(x: frame.minX - visible.minX * zoom, y: frame.minY - visible.minY * zoom)
        context.scaleBy(x: zoom, y: zoom)
        ShapeRenderer.draw(model.shapes)
        context.restoreGState()

        drawSelection()
        drawCropFrame(in: frame)
    }

    /// The view is flipped, so an image has to be turned to stand upright.
    private func draw(_ image: CGImage, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private func drawSelection() {
        guard let shape = model.shape(model.selectedID) else { return }
        NSColor.controlAccentColor.setStroke()
        if shape.text != nil {
            let outline = NSBezierPath(rect: toView(shape.bounds).insetBy(dx: -3, dy: -3))
            outline.setLineDash([4, 3], count: 2, phase: 0)
            outline.stroke()
            return
        }
        for point in [shape.start, shape.end] {
            let center = toView(point)
            let handle = NSBezierPath(ovalIn: NSRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
            NSColor.white.setFill()
            handle.fill()
            handle.lineWidth = 1.5
            handle.stroke()
        }
    }

    private func drawCropFrame(in frame: CGRect) {
        guard let pending = model.pendingCrop else { return }
        let rect = toView(pending)
        let shade = NSBezierPath(rect: frame)
        shade.append(NSBezierPath(rect: rect))
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.5).setFill()
        shade.fill()

        NSColor.white.setStroke()
        let outline = NSBezierPath(rect: rect)
        outline.lineWidth = 1.5
        outline.stroke()
        for handle in CropHandle.allCases where handle != .move {
            let center = handle.point(in: rect)
            let square = NSRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)
            NSColor.white.setFill()
            square.fill()
            NSColor.black.withAlphaComponent(0.6).setStroke()
            NSBezierPath(rect: square).stroke()
        }
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        commitText()
        window?.makeFirstResponder(self)
        let point = imagePoint(event), zoom = zoom
        func near(_ other: CGPoint, _ distance: CGFloat) -> Bool {
            hypot(point.x - other.x, point.y - other.y) <= distance / zoom
        }

        switch model.tool {
        case .crop:
            guard let rect = model.pendingCrop else { return }
            let handle = CropHandle.allCases.first { $0 != .move && near($0.point(in: rect), 10) }
                ?? (rect.contains(point) ? .move : nil)
            if let handle { drag = .crop(handle, from: rect, at: point) }
        case .select:
            if let selected = model.shape(model.selectedID), selected.text == nil {
                if near(selected.start, 8) { return drag = .endpoint(selected.id, isStart: true, started: false) }
                if near(selected.end, 8) { return drag = .endpoint(selected.id, isStart: false, started: false) }
            }
            guard let hit = model.shapes.last(where: { $0.contains(point, tolerance: 6 / zoom) }) else {
                return model.select(nil)
            }
            model.select(hit.id)
            if event.clickCount == 2, hit.text != nil {
                beginText(at: hit.start, editing: hit)
            } else {
                drag = .move(hit.id, last: point, started: false)
            }
        case .text:
            beginText(at: point, editing: nil)
        case .line, .arrow, .rectangle, .oval:
            let kind: Annotation.Kind = switch model.tool {
            case .line: .line
            case .arrow: .arrow
            case .rectangle: .rectangle
            default: .oval
            }
            model.checkpoint()
            let shape = Annotation(
                kind: kind, start: point, end: point, color: model.color, lineWidth: model.lineWidth,
                fontSize: model.fontSize)
            model.shapes.append(shape)
            model.select(shape.id)
            drag = .create(shape.id)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = imagePoint(event), shift = event.modifierFlags.contains(.shift)
        switch drag {
        case .none:
            break
        case .create(let id):
            model.update(id) { $0.end = Self.constrain(point, from: $0.start, kind: $0.kind, shift) }
        case .endpoint(let id, let isStart, let started):
            if !started { model.checkpoint() }
            drag = .endpoint(id, isStart: isStart, started: true)
            model.update(id) {
                if isStart {
                    $0.start = Self.constrain(point, from: $0.end, kind: $0.kind, shift)
                } else {
                    $0.end = Self.constrain(point, from: $0.start, kind: $0.kind, shift)
                }
            }
        case .move(let id, let last, let started):
            if !started { model.checkpoint() }
            drag = .move(id, last: point, started: true)
            model.update(id) { $0.move(by: CGSize(width: point.x - last.x, height: point.y - last.y)) }
        case .crop(let handle, let from, let start):
            // The ratio of the frame is kept, Shift lets every side go its own way.
            model.pendingCrop = CropMath.drag(
                from, handle: handle, by: CGSize(width: point.x - start.x, height: point.y - start.y),
                in: model.visible, ratio: shift ? nil : from.width / from.height)
        }
    }

    override func mouseUp(with event: NSEvent) {
        // A click without a drag leaves nothing behind.
        if case .create(let id) = drag, let shape = model.shape(id),
           hypot(shape.end.x - shape.start.x, shape.end.y - shape.start.y) < 3 / zoom {
            model.undo()
        }
        drag = .none
    }

    /// Shift: lines snap to every 45 degrees, rectangles and ovals get equal sides.
    private static func constrain(_ point: CGPoint, from origin: CGPoint, kind: Annotation.Kind, _ shift: Bool) -> CGPoint {
        guard shift else { return point }
        let dx = point.x - origin.x, dy = point.y - origin.y
        switch kind {
        case .line, .arrow:
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4), length = hypot(dx, dy)
            return CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
        default:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: origin.x + (dx < 0 ? -side : side), y: origin.y + (dy < 0 ? -side : side))
        }
    }

    // MARK: Text

    private func beginText(at origin: CGPoint, editing shape: Annotation?) {
        let size = (shape?.fontSize ?? model.fontSize) * zoom
        let field = NSTextField(string: shape?.text ?? "")
        field.font = Annotation.font(size: size)
        field.textColor = NSColor(cgColor: (shape?.color ?? model.color).cgColor)
        field.isBordered = false
        field.backgroundColor = NSColor.white.withAlphaComponent(0.25)
        field.placeholderString = "Text"
        field.delegate = self
        let position = toView(origin)
        // The field insets its text by 2 points, so the text doesn't jump when it is committed.
        field.frame = NSRect(
            x: position.x - 2, y: position.y, width: max(120, bounds.maxX - position.x - 8),
            height: ceil(size * 1.25) + 2)
        if let shape {
            model.checkpoint()
            model.remove(shape.id)
        }
        editedShape = shape
        textOrigin = origin
        textField = field
        addSubview(field)
        window?.makeFirstResponder(field)
    }

    private func commitText() {
        guard let field = textField else { return }
        // Cleared first: removing the field ends its editing, which calls this again.
        textField = nil
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.removeFromSuperview()
        let edited = editedShape
        editedShape = nil
        guard !text.isEmpty else { return }
        var shape = edited ?? Annotation(
            kind: .text(text), start: textOrigin, end: textOrigin, color: model.color,
            lineWidth: model.lineWidth, fontSize: model.fontSize)
        shape.kind = .text(text)
        if edited == nil { model.checkpoint() }
        model.shapes.append(shape)
        model.select(shape.id)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        commitText()
        window?.makeFirstResponder(self)
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case kVK_Delete, kVK_ForwardDelete:
            model.deleteSelected()
        case kVK_Return where model.tool == .crop, kVK_ANSI_KeypadEnter where model.tool == .crop:
            model.applyCrop()
        case kVK_Escape:
            if model.tool == .crop { model.tool = .select } else { model.select(nil) }
        default:
            super.keyDown(with: event)
        }
    }
}
