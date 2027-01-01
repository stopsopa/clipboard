import AppKit
import Carbon.HIToolbox
import ClipboardCore
import Combine

/// The drawing area of the editor: shows the image with the shapes over it and turns the
/// mouse into shapes, moves and the crop frame. All state lives in `EditorModel`, except for
/// what is only about looking at it: zoom, scrolling and the alignment guides.
///
/// Modifiers mean the same for a pasted image and a selected area:
/// - none: the pixels (drag inside moves them, a handle resizes them)
/// - Control: only the border (clips a floating image, changes which area is selected)
/// - Option: a handle rotates, a drag inside moves a copy
/// - Shift: frees the ratio of a corner which resizes, as in the crop tool. Everything else it
///   constrains (one direction, steps of 15 degrees, the ratio while clipping)
/// - Command: no snapping
final class CanvasView: NSView, NSTextFieldDelegate {
    /// What a drag does to a floating layer.
    private enum LayerDrag {
        case move, rotate
        case resize(CropHandle), clip(CropHandle)
    }

    /// Places are in the image; a drag always starts again from the state at its beginning, so
    /// nothing adds up and going back with the mouse undoes it.
    private enum Drag {
        case none
        case create(UUID)
        /// Freehand: the way of the mouse is added to the points of the shape.
        case stroke(UUID)
        case move(UUID, from: ImageDocument, at: CGPoint, started: Bool)
        case endpoint(UUID, isStart: Bool, started: Bool)
        /// A shape with handles. No handle: rotates it.
        case box(UUID, CropHandle?, from: Annotation, at: CGPoint, started: Bool)
        case crop(CropHandle, from: CGRect, at: CGPoint)
        /// Draws the rectangle for a new text. A click without a drag writes without one.
        case textArea(at: CGPoint)
        case textBox(UUID, CropHandle, from: ImageDocument, at: CGPoint, started: Bool)
        case compare
        case marquee(at: CGPoint)
        case border(CropHandle, from: CGRect, at: CGPoint)
        /// On the selected area: its pixels are taken out only when the mouse really moves.
        case lift(LayerDrag, copy: Bool, at: CGPoint)
        case layer(LayerDrag, from: FloatingLayer, at: CGPoint)
    }

    private struct Viewport {
        var zoom: CGFloat
        /// The place in the image which is in the middle of the view.
        var center: CGPoint
    }

    private let model: EditorModel
    private var subscription: AnyCancellable?
    private var drag = Drag.none
    private var textField: NSTextField?
    private var textOrigin = CGPoint.zero
    /// The rectangle of the text which is written, zero without one.
    private var textBox = CGSize.zero
    /// The handles around the field, and the text as it was when one of them was pressed.
    private var fieldHandles: [(handle: CropHandle, view: TextHandleView)] = []
    private var fieldPress: (shape: Annotation, at: CGPoint)?
    /// The rectangle while it is drawn.
    private var pendingTextArea: CGRect?
    /// The text shape taken out of the model while it is edited.
    private var editedShape: Annotation?

    private let effects = EffectCache()
    /// Set by zooming and scrolling. Without it the whole image is fitted into the view.
    private var manual: Viewport?
    /// The viewport during a drag. It must not follow the growing canvas, otherwise the image
    /// would shrink away under the mouse.
    private var frozen: Viewport?
    private var guides = SnapMath.Result()
    private var autoscroll: Timer?
    private var dragFlags: NSEvent.ModifierFlags = []
    /// Where the mouse is in the window now, nil when its button is up. Asked by the autoscroll
    /// and not taken from the last event, which may be old while drawing keeps the app busy.
    /// A variable for the tests, which have no real mouse.
    var heldMouse: (NSWindow) -> CGPoint? = { window in
        NSEvent.pressedMouseButtons & 1 == 1 ? window.mouseLocationOutsideOfEventStream : nil
    }
    private var loadingPaste = false

    private static let margin: CGFloat = 24
    /// Distance of the rotation knob from the top side.
    private static let knobDistance: CGFloat = 26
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
        clipsToBounds = true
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
        if let bar = compareGrip { addCursorRect(bar, cursor: .resizeLeftRight) }
    }

    // MARK: Geometry: points of the view <-> pixels of the image

    private var viewport: Viewport {
        // While a layer is rotated a fitted image keeps fitting: its corners make the image larger
        // on all sides at once, and there is no edge the mouse could scroll to.
        var isRotating = false
        if case .layer(.rotate, _, _) = drag { isRotating = true }
        if let current = manual != nil || !isRotating ? frozen ?? manual : nil { return current }
        let visible = model.visible
        return Viewport(
            zoom: max(0.01, min(
                (bounds.width - 2 * Self.margin) / visible.width,
                (bounds.height - 2 * Self.margin) / visible.height, 8)),
            center: CGPoint(x: visible.midX, y: visible.midY))
    }

    private var zoom: CGFloat { viewport.zoom }

    /// Where the kept part of the image is drawn.
    private var displayRect: CGRect { toView(model.visible) }

    private func toImage(_ point: CGPoint, in other: Viewport? = nil) -> CGPoint {
        let viewport = other ?? viewport
        return CGPoint(
            x: viewport.center.x + (point.x - bounds.midX) / viewport.zoom,
            y: viewport.center.y + (point.y - bounds.midY) / viewport.zoom)
    }

    func toView(_ point: CGPoint) -> CGPoint {
        let viewport = viewport
        return CGPoint(
            x: bounds.midX + (point.x - viewport.center.x) * viewport.zoom,
            y: bounds.midY + (point.y - viewport.center.y) * viewport.zoom)
    }

    private func toView(_ rect: CGRect) -> CGRect {
        CGRect(origin: toView(rect.origin), size: CGSize(width: rect.width * zoom, height: rect.height * zoom))
    }

    /// The strip around the comparison bar which takes the mouse. No bar while cropping:
    /// its handle would sit on the handles of the crop frame. The same for a selected area.
    private var compareGrip: CGRect? {
        guard model.tool != .crop, model.tool != .area else { return nil }
        let frame = displayRect
        return CGRect(
            x: frame.minX + frame.width * model.compare - 7, y: frame.minY, width: 14, height: frame.height)
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        toImage(convert(event.locationInWindow, from: nil))
    }

    // MARK: Zoom and scrolling

    private func setViewport(_ next: Viewport) {
        let canvas = model.visible
        manual = Viewport(
            zoom: min(max(next.zoom, 0.02), 32),
            // Some of the image always stays in sight.
            center: CGPoint(
                x: min(max(next.center.x, canvas.minX), canvas.maxX),
                y: min(max(next.center.y, canvas.minY), canvas.maxY)))
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    /// `anchor` (in the view) keeps showing the same place of the image.
    private func zoom(by factor: CGFloat, around anchor: CGPoint) {
        commitText()
        let place = toImage(anchor), next = min(max(zoom * factor, 0.02), 32)
        setViewport(Viewport(zoom: next, center: CGPoint(
            x: place.x - (anchor.x - bounds.midX) / next, y: place.y - (anchor.y - bounds.midY) / next)))
    }

    private func zoomToFit() {
        commitText()
        manual = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func magnify(with event: NSEvent) {
        guard frozen == nil else { return }
        zoom(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        guard frozen == nil else { return }
        // A wheel reports lines, a trackpad points.
        let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        if event.modifierFlags.contains(.command) {
            let factor = exp(event.scrollingDeltaY * step / 200)
            return zoom(by: factor, around: convert(event.locationInWindow, from: nil))
        }
        // Everything is in sight, there is nowhere to go.
        if manual == nil { return }
        commitText()
        var next = viewport
        next.center.x -= event.scrollingDeltaX * step / next.zoom
        next.center.y -= event.scrollingDeltaY * step / next.zoom
        setViewport(next)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let frame = displayRect
        Self.checker.setFill()
        frame.fill()

        context.saveGState()
        context.clip(to: frame)
        let origin = toView(CGPoint.zero), zoom = zoom
        context.translateBy(x: origin.x, y: origin.y)
        context.scaleBy(x: zoom, y: zoom)
        effects.draft = frozen != nil
        ShapeRenderer.draw(model.document, cache: effects)
        effects.prune(keeping: model.shapes)
        model.layer?.draw(in: context)
        context.restoreGState()

        drawComparison(in: frame, context)
        drawSelection()
        drawTextArea()
        drawCropFrame(in: frame)
        drawArea(in: frame)
        drawGuides()
    }

    /// Right of the bar: the encoded result, to judge what quality and size cost.
    private func drawComparison(in frame: CGRect, _ context: CGContext) {
        guard let grip = compareGrip else { return }
        let x = grip.midX
        if let result = model.encoded?.image {
            context.saveGState()
            context.clip(to: CGRect(x: x, y: frame.minY, width: frame.maxX - x, height: frame.height))
            Self.checker.setFill()
            frame.fill()
            ShapeRenderer.draw(result, in: toView(model.encoded?.area ?? model.visible), context)
            context.restoreGState()
        }

        NSColor.black.withAlphaComponent(0.55).setFill()
        NSRect(x: x - 1.5, y: frame.minY, width: 3, height: frame.height).fill(using: .sourceOver)
        NSColor.white.setFill()
        NSRect(x: x - 0.5, y: frame.minY, width: 1, height: frame.height).fill()
        let knob = NSBezierPath(ovalIn: NSRect(x: x - 11, y: frame.midY - 11, width: 22, height: 22))
        knob.fill()
        NSColor.black.withAlphaComponent(0.55).setStroke()
        knob.stroke()
        let arrows = NSAttributedString(string: "◂▸", attributes: [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.black, .kern: -1,
        ])
        let size = arrows.size()
        arrows.draw(at: NSPoint(x: x - size.width / 2, y: frame.midY - size.height / 2))

        // Captions, as long as there is room for them on their side of the bar.
        for (text, left) in [("edited", true), ("result", false)] {
            let caption = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.white,
            ])
            let width = caption.size().width + 10
            guard left ? x - frame.minX > width + 8 : frame.maxX - x > width + 8 else { continue }
            let box = NSRect(x: left ? x - width - 6 : x + 6, y: frame.minY + 6, width: width, height: 16)
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
            caption.draw(at: NSPoint(x: box.minX + 5, y: box.minY + 1.5))
        }
    }

    private func drawSelection() {
        guard let shape = model.shape(model.selectedID) else { return }
        NSColor.controlAccentColor.setStroke()
        if shape.hasHandles { return drawBox(shape) }
        if shape.text != nil {
            let outline = NSBezierPath(rect: toView(shape.bounds).insetBy(dx: -3, dy: -3))
            outline.setLineDash([4, 3], count: 2, phase: 0)
            outline.stroke()
            for handle in Self.handles(CropHandle.allCases, on: toView(shape.bounds).size) {
                drawHandle(at: handle.point(in: toView(shape.bounds).insetBy(dx: -3, dy: -3)), side: 8)
            }
            return
        }
        for point in [shape.start, shape.end] {
            drawHandle(at: toView(point), side: 10)
        }
    }

    /// Handles like the ones of a selected area, with the knob when the shape can be rotated.
    private func drawBox(_ shape: Annotation) {
        let outline = NSBezierPath()
        let corners = [CropHandle.topLeft, .topRight, .bottomRight, .bottomLeft].map { toView(shape.point(of: $0)) }
        outline.move(to: corners[0])
        corners.dropFirst().forEach { outline.line(to: $0) }
        outline.close()
        outline.setLineDash([4, 3], count: 2, phase: 0)
        outline.stroke()
        for handle in handles(of: shape) { drawHandle(at: toView(shape.point(of: handle)), side: 10) }
        guard shape.isRotatable else { return }
        let knob = knobPlace(top: toView(shape.point(of: .top)), angle: shape.angle)
        let stem = NSBezierPath()
        stem.move(to: toView(shape.point(of: .top)))
        stem.line(to: knob)
        stem.stroke()
        NSColor.controlAccentColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: knob.x - 5.5, y: knob.y - 5.5, width: 11, height: 11)).fill()
    }

    /// A press on a handle or the knob of the selected shape, nil beside them.
    private func boxDrag(_ shape: Annotation, at point: CGPoint, option: Bool) -> Drag? {
        let place = toView(point)
        // On a tiny shape the handles must leave something to move it with.
        let size = min(shape.bounds.width, shape.bounds.height) * zoom, reach = min(10, max(5, size / 3))
        func near(_ other: CGPoint) -> Bool { hypot(other.x - place.x, other.y - place.y) <= reach }
        if shape.isRotatable, near(knobPlace(top: toView(shape.point(of: .top)), angle: shape.angle)) {
            return .box(shape.id, nil, from: shape, at: point, started: false)
        }
        let handle = handles(of: shape).first { near(toView(shape.point(of: $0))) }
        return handle.map { .box(shape.id, option && shape.isRotatable ? nil : $0, from: shape, at: point, started: false) }
    }

    private func drawHandle(at center: CGPoint, side: CGFloat) {
        let handle = NSBezierPath(
            ovalIn: NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side))
        NSColor.white.setFill()
        handle.fill()
        handle.lineWidth = 1.5
        handle.stroke()
    }

    /// The handles there is room for on a shape of this size in the view. A small one has only its
    /// corners, otherwise nothing of it would be left to drag.
    private static func handles(_ all: [CropHandle], on size: CGSize) -> [CropHandle] {
        let hasCorners = all.contains { $0.isCorner }
        return all.filter {
            switch $0 {
            case .move: false
            case .top, .bottom: size.width >= 60 || !hasCorners
            case .left, .right: size.height >= 30 || !hasCorners
            default: true
            }
        }
    }

    private func handles(of shape: Annotation) -> [CropHandle] {
        func length(_ a: CropHandle, _ b: CropHandle) -> CGFloat {
            hypot(shape.point(of: a).x - shape.point(of: b).x, shape.point(of: a).y - shape.point(of: b).y) * zoom
        }
        return Self.handles(
            shape.handles, on: CGSize(width: length(.left, .right), height: length(.top, .bottom)))
    }

    private func textHandle(of shape: Annotation?, at place: CGPoint) -> CropHandle? {
        guard let shape, shape.text != nil else { return nil }
        let rect = toView(shape.bounds)
        return Self.handles(CropHandle.allCases, on: rect.size).first {
            let center = $0.point(in: rect.insetBy(dx: -3, dy: -3))
            return hypot(center.x - place.x, center.y - place.y) <= 7
        }
    }

    private func drawTextArea() {
        // Drawn now, or already around the text which is written.
        guard let box = pendingTextArea.map({ toView($0) }) ?? textField?.frame.insetBy(dx: -1, dy: -1)
        else { return }
        NSColor.controlAccentColor.setStroke()
        let outline = NSBezierPath(rect: box)
        outline.setLineDash([4, 3], count: 2, phase: 0)
        outline.stroke()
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

    /// The selected area or the floating layer: border, handles, rotation knob and size.
    private func drawArea(in frame: CGRect) {
        let corners: [CGPoint], size: CGSize, angle: CGFloat
        let handles = CropHandle.allCases.filter { $0 != .move }
        var centers: [(CropHandle, CGPoint)]
        if let layer = model.layer {
            corners = layer.corners.map { toView($0) }
            size = layer.size
            angle = layer.angle
            centers = handles.map { ($0, toView(layer.point(of: $0))) }
        } else if let selection = model.selection {
            let rect = toView(selection)
            corners = [CropHandle.topLeft, .topRight, .bottomRight, .bottomLeft].map { $0.point(in: rect) }
            size = selection.size
            angle = 0
            centers = handles.map { ($0, $0.point(in: rect)) }
            let shade = NSBezierPath(rect: frame)
            shade.append(NSBezierPath(rect: rect))
            shade.windingRule = .evenOdd
            NSColor.black.withAlphaComponent(0.25).setFill()
            shade.fill()
        } else {
            return
        }

        let border = NSBezierPath()
        border.move(to: corners[0])
        corners.dropFirst().forEach { border.line(to: $0) }
        border.close()
        // White under the colour, so the line is seen on light, dark and blue images.
        border.lineWidth = 3
        NSColor.white.withAlphaComponent(0.9).setStroke()
        border.stroke()
        border.lineWidth = 1.5
        // Dashed while it is only a border, solid once the pixels are in the hand.
        if model.layer == nil { border.setLineDash([6, 4], count: 2, phase: 0) }
        NSColor.controlAccentColor.setStroke()
        border.stroke()

        if let knob = rotationKnob, let top = centers.first(where: { $0.0 == .top })?.1 {
            let stem = NSBezierPath()
            stem.move(to: top)
            stem.line(to: knob)
            stem.lineWidth = 1.5
            stem.stroke()
            centers.append((.move, knob))
        }
        for (handle, center) in centers {
            // Sides are flat bars, corners (and the knob) are round.
            let bar = handle == .top || handle == .bottom ? NSSize(width: 16, height: 7)
                : handle == .left || handle == .right ? NSSize(width: 7, height: 16) : NSSize(width: 11, height: 11)
            let path = NSBezierPath(
                roundedRect: NSRect(x: -bar.width / 2, y: -bar.height / 2, width: bar.width, height: bar.height),
                xRadius: min(bar.width, bar.height) / 2, yRadius: min(bar.width, bar.height) / 2)
            var place = AffineTransform(translationByX: center.x, byY: center.y)
            place.rotate(byRadians: angle)
            path.transform(using: place)
            (handle == .move ? NSColor.controlAccentColor : .white).setFill()
            path.fill()
            path.lineWidth = 1.5
            (handle == .move ? NSColor.white : .controlAccentColor).setStroke()
            path.stroke()
        }

        var text = "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
        if angle != 0 {
            let degrees = (angle * 180 / .pi).truncatingRemainder(dividingBy: 360)
            text += String(format: "  %.1f°", degrees > 180 ? degrees - 360 : degrees < -180 ? degrees + 360 : degrees)
        }
        let caption = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white,
        ])
        let width = caption.size().width + 12
        let low = corners.map(\.y).max()! + 12, middle = (corners.map(\.x).min()! + corners.map(\.x).max()!) / 2
        let box = NSRect(
            x: min(max(middle - width / 2, 4), bounds.maxX - width - 4), y: min(max(low, 4), bounds.maxY - 22),
            width: width, height: 18)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
        caption.draw(at: NSPoint(x: box.minX + 6, y: box.minY + 2))
    }

    private func drawGuides() {
        NSColor.systemPink.setFill()
        if let x = guides.x {
            NSRect(x: toView(CGPoint(x: x, y: 0)).x - 0.5, y: 0, width: 1, height: bounds.height).fill()
        }
        if let y = guides.y {
            NSRect(x: 0, y: toView(CGPoint(x: 0, y: y)).y - 0.5, width: bounds.width, height: 1).fill()
        }
    }

    /// Where the knob which rotates is drawn, in the view.
    private var rotationKnob: CGPoint? {
        let top: CGPoint, angle: CGFloat
        if let layer = model.layer {
            top = toView(layer.point(of: .top))
            angle = layer.angle
        } else if let selection = model.selection {
            top = toView(CropHandle.top.point(in: selection))
            angle = 0
        } else {
            return nil
        }
        return knobPlace(top: top, angle: angle)
    }

    /// `top` is the middle of the upper side.
    private func knobPlace(top: CGPoint, angle: CGFloat) -> CGPoint {
        // Inside when there is no room above, for example with everything selected.
        let fits = bounds.insetBy(dx: 8, dy: 8)
            .contains(CGPoint(x: top.x + sin(angle) * Self.knobDistance, y: top.y - cos(angle) * Self.knobDistance))
        let distance = fits ? Self.knobDistance : -Self.knobDistance
        return CGPoint(x: top.x + sin(angle) * distance, y: top.y - cos(angle) * distance)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        commitText()
        window?.makeFirstResponder(self)
        frozen = viewport
        let point = imagePoint(event), zoom = zoom
        func near(_ other: CGPoint, _ distance: CGFloat) -> Bool {
            hypot(point.x - other.x, point.y - other.y) <= distance / zoom
        }

        if model.tool == .select, let selected = model.shape(model.selectedID),
           let handle = textHandle(of: selected, at: toView(point)) {
            return drag = .textBox(selected.id, handle, from: model.document, at: point, started: false)
        }
        if model.tool == .select, let selected = model.shape(model.selectedID) {
            if let box = boxDrag(selected, at: point, option: event.modifierFlags.contains(.option)) {
                return drag = box
            }
            if selected.hasEndpoints, !selected.hasHandles {
                if near(selected.start, 10) { return drag = .endpoint(selected.id, isStart: true, started: false) }
                if near(selected.end, 10) { return drag = .endpoint(selected.id, isStart: false, started: false) }
            }
        }
        // The comparison bar goes before the tools: it lies over everything.
        // Only the handles of the selected shape are more important, they would be out of reach under it.
        if compareGrip?.contains(convert(event.locationInWindow, from: nil)) == true { return drag = .compare }

        switch model.tool {
        case .area:
            areaMouseDown(event, at: point)
        case .crop:
            guard let rect = model.pendingCrop else { return }
            let handle = CropHandle.allCases.first { $0 != .move && near($0.point(in: rect), 10) }
                ?? (rect.contains(point) ? .move : nil)
            if let handle { drag = .crop(handle, from: rect, at: point) }
        case .select:
            guard let hit = model.document.shape(at: point, tolerance: 8 / zoom, selected: model.selectedID)
            else {
                return model.select(nil)
            }
            model.select(hit.id)
            if event.clickCount == 2, hit.text != nil {
                beginText(at: hit.start, box: hit.box, editing: hit)
            } else {
                drag = .move(hit.id, from: model.document, at: point, started: false)
            }
        case .text:
            if let hit = model.shapes.last(where: { $0.text != nil && $0.contains(point, tolerance: 0) }) {
                beginText(at: hit.start, box: hit.box, editing: hit)
            } else {
                model.select(nil)
                drag = .textArea(at: point)
            }
        case .badge, .stamp:
            model.checkpoint()
            let shape = model.newShape(
                model.tool == .badge ? .badge(model.nextBadge) : .stamp(model.options.stamp), at: point)
            model.shapes.append(shape)
            model.select(shape.id)
            // The same press can still drag it into place.
            drag = .move(shape.id, from: model.document, at: point, started: true)
        case .line, .arrow, .rectangle, .oval, .highlighter, .redact, .spotlight, .eraser:
            let brush = model.options.redactBrush
            let kind: Annotation.Kind = switch model.tool {
            case .line: .line
            case .arrow: .arrow
            case .rectangle: .rectangle
            case .highlighter: .highlighter
            case .redact: .redact(model.options.redaction, brush: brush)
            case .spotlight: .spotlight(ellipse: model.options.ellipse)
            case .eraser: .eraser
            default: .oval
            }
            model.checkpoint()
            var shape = model.newShape(kind, at: point)
            if !shape.hasEndpoints { shape.points = [point] }
            model.shapes.append(shape)
            // The eraser leaves no object which could be selected.
            model.select(kind == .eraser ? nil : shape.id)
            drag = shape.hasEndpoints ? .create(shape.id) : .stroke(shape.id)
        }
    }

    /// A press with the area tool: on a handle, inside, or beside the selection.
    private func areaMouseDown(_ event: NSEvent, at point: CGPoint) {
        let place = convert(event.locationInWindow, from: nil)
        let control = event.modifierFlags.contains(.control), option = event.modifierFlags.contains(.option)
        let layer = model.layer, selection = model.selection
        func center(_ handle: CropHandle) -> CGPoint? {
            (layer?.point(of: handle) ?? selection.map { handle.point(in: $0) }).map { toView($0) }
        }
        let handle = CropHandle.allCases.first {
            guard $0 != .move, let center = center($0) else { return false }
            return hypot(center.x - place.x, center.y - place.y) <= 10
        }
        let onKnob = rotationKnob.map { hypot($0.x - place.x, $0.y - place.y) <= 10 } ?? false
        let inside = layer?.contains(point) ?? selection?.contains(point) ?? false

        guard onKnob || handle != nil || inside else {
            // A pasted image waits for ↩ or ⎋, a click beside it must not decide that.
            if layer?.isNew == true { return }
            model.placeLayer()
            model.selection = nil
            return drag = .marquee(at: clampedToCanvas(point))
        }
        let mode: LayerDrag
        if onKnob {
            mode = .rotate
        } else if let handle {
            mode = option ? .rotate : control ? .clip(handle) : .resize(handle)
        } else {
            mode = control ? .clip(.move) : .move
        }
        if let layer {
            drag = .layer(mode, from: layer, at: point)
        } else if case .clip(let handle) = mode, let selection {
            drag = .border(handle, from: selection, at: point)
        } else {
            drag = .lift(mode, copy: option && handle == nil && !onKnob, at: point)
        }
    }

    private func clampedToCanvas(_ point: CGPoint) -> CGPoint {
        let canvas = model.document.canvas
        return CGPoint(
            x: min(max(point.x, canvas.minX), canvas.maxX), y: min(max(point.y, canvas.minY), canvas.maxY))
    }

    override func mouseDragged(with event: NSEvent) {
        dragFlags = event.modifierFlags
        continueDrag(event.locationInWindow)
        if autoscrollStep(event.locationInWindow) == .zero { stopAutoscroll() } else { startAutoscroll() }
    }

    /// Also called by the autoscroll: the mouse rests, but the image moves under it.
    /// `mouse` is in the window.
    private func continueDrag(_ mouse: CGPoint) {
        let snaps = !dragFlags.contains(.command)
        guides = SnapMath.Result()
        // Always measured as at the press, also when the image is zoomed meanwhile. Otherwise
        // the zoom would change the angle, and that the zoom again.
        let point = toImage(convert(mouse, from: nil), in: frozen), shift = dragFlags.contains(.shift)
        switch drag {
        case .none:
            break
        case .compare:
            let frame = displayRect
            let x = convert(mouse, from: nil).x
            model.compare = min(max((x - frame.minX) / frame.width, 0), 1)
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
        case .stroke(let id):
            model.update(id) {
                // Shift: a straight line from the first point, as with a ruler.
                if shift, let first = $0.points.first {
                    $0.points = [first, Self.constrain(point, from: first, kind: .line, true)]
                } else if let last = $0.points.last, hypot(point.x - last.x, point.y - last.y) >= 1 {
                    $0.points.append(point)
                }
            }
        case .move(let id, let from, let start, let started):
            if !started { model.checkpoint() }
            drag = .move(id, from: from, at: start, started: true)
            guard let index = from.shapes.firstIndex(where: { $0.id == id }) else { return }
            var next = from
            next.shapes[index].move(by: moved(from: start, to: point, oneAxis: shift))
            if snaps {
                let others = from.shapes.filter { $0.id != id && $0.points.isEmpty }.map(\.bounds)
                guides = SnapMath.snap(
                    next.shapes[index].bounds, to: [from.canvas] + others, tolerance: 6 / zoom)
                next.shapes[index].move(by: guides.delta)
            }
            if next.shapes[index].growsCanvas { next.expand(toInclude: next.shapes[index].bounds) }
            model.document = next
        case .box(let id, let handle, let from, let start, let started):
            if !started { model.checkpoint() }
            drag = .box(id, handle, from: from, at: start, started: true)
            model.update(id) {
                if let handle {
                    $0.resize(
                        handle, from: from, by: moved(from: start, to: point, oneAxis: false), keepRatio: shift)
                } else {
                    $0.angle = Self.rotated(
                        from.angle, around: from.center, from: start, to: point, steps: shift, snaps: snaps)
                }
            }
        case .textArea(let start):
            pendingTextArea = CGRect(
                x: min(start.x, point.x), y: min(start.y, point.y), width: abs(point.x - start.x),
                height: abs(point.y - start.y))
            needsDisplay = true
        case .textBox(let id, let handle, let from, let start, let started):
            if !started { model.checkpoint() }
            drag = .textBox(id, handle, from: from, at: start, started: true)
            guard let index = from.shapes.firstIndex(where: { $0.id == id }) else { return }
            var next = from
            next.shapes[index].resizeText(
                handle, from: from.shapes[index], by: moved(from: start, to: point, oneAxis: false))
            // A narrow rectangle gets high, the end of the text must not be cut off.
            next.expand(toInclude: next.shapes[index].bounds)
            model.document = next
        case .marquee(let start):
            let end = clampedToCanvas(Self.constrain(point, from: start, kind: .rectangle, shift))
            let rect = CGRect(
                x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x),
                height: abs(end.y - start.y)).integral.intersection(model.document.canvas)
            model.selection = rect.width >= 2 && rect.height >= 2 ? rect : nil
        case .border(let handle, let from, let start):
            model.selection = CropMath.drag(
                from, handle: handle, by: moved(from: start, to: point, oneAxis: shift && handle == .move),
                in: model.document.canvas, ratio: shift ? from.width / from.height : nil).integral
        case .lift(let mode, let copy, let start):
            guard hypot(point.x - start.x, point.y - start.y) >= 2 / zoom else { return }
            model.liftSelection(copy: copy)
            guard let layer = model.layer else { return drag = .none }
            drag = .layer(mode, from: layer, at: start)
            continueDrag(mouse)
        case .layer(let mode, let from, let start):
            dragLayer(mode, from: from, start: start, point: point, shift: shift, snaps: snaps)
        case .crop(let handle, let from, let start):
            // The ratio of the frame is kept, Shift lets every side go its own way.
            model.pendingCrop = CropMath.drag(
                from, handle: handle, by: CGSize(width: point.x - start.x, height: point.y - start.y),
                in: model.visible, ratio: shift ? nil : from.width / from.height)
        }
    }

    private func moved(from start: CGPoint, to point: CGPoint, oneAxis: Bool) -> CGSize {
        var delta = CGSize(width: point.x - start.x, height: point.y - start.y)
        if oneAxis {
            if abs(delta.width) >= abs(delta.height) { delta.height = 0 } else { delta.width = 0 }
        }
        return delta
    }

    private func dragLayer(
        _ mode: LayerDrag, from: FloatingLayer, start: CGPoint, point: CGPoint, shift: Bool, snaps: Bool
    ) {
        var layer = from
        // An empty canvas is not shown, a guide at its edge would come from nowhere.
        let targets = (from.isEverything ? [] : [model.document.canvas]) + model.shapes.filter { $0.points.isEmpty }.map(\.bounds)
        switch mode {
        case .move:
            let delta = moved(from: start, to: point, oneAxis: shift)
            layer.center.x += delta.width
            layer.center.y += delta.height
            if snaps {
                guides = SnapMath.snap(layer.bounds, to: targets, tolerance: 6 / zoom)
                layer.center.x += guides.delta.width
                layer.center.y += guides.delta.height
            }
        case .resize(let handle):
            var delta = moved(from: start, to: point, oneAxis: false)
            // A picture is rarely meant to be distorted. A side is there to stretch it.
            let keepRatio = handle.isCorner && !shift
            if snaps && keepRatio && from.angle == 0 {
                delta = snappedCorner(handle, of: from, by: delta, to: targets)
            } else if snaps && !keepRatio && from.angle == 0 {
                let corner = from.point(of: handle)
                let target = CGRect(
                    x: corner.x + delta.width, y: corner.y + delta.height, width: 0, height: 0)
                guides = SnapMath.snap(target, to: targets, tolerance: 6 / zoom)
                if !handle.movesX { guides.x = nil }
                if !handle.movesY { guides.y = nil }
                delta.width += guides.delta.width
                delta.height += guides.delta.height
            }
            layer.resize(handle, by: delta, keepRatio: keepRatio)
        case .clip(let handle):
            layer.clip(
                handle, by: moved(from: start, to: point, oneAxis: shift && handle == .move), keepRatio: shift)
        case .rotate:
            layer.angle = Self.rotated(
                from.angle, around: from.center, from: start, to: point, steps: shift, snaps: snaps)
        }
        model.setLayer(layer)
    }

    /// The angle after the mouse went from `start` to `point` around `center`. `steps`: 15 degrees.
    private static func rotated(
        _ old: CGFloat, around center: CGPoint, from start: CGPoint, to point: CGPoint, steps: Bool, snaps: Bool
    ) -> CGFloat {
        let before = atan2(start.y - center.y, start.x - center.x)
        let now = atan2(point.y - center.y, point.x - center.x)
        var angle = old + now - before
        let step: CGFloat = steps ? .pi / 12 : .pi / 2
        let nearest = (angle / step).rounded() * step
        // Without Shift only the right angles pull, and only from close by.
        if steps || (snaps && abs(angle - nearest) < .pi / 90) { angle = nearest }
        // A full turn is no turn: only an angle of exactly 0 keeps the pixels sharp.
        angle = angle.remainder(dividingBy: 2 * .pi)
        return abs(angle) < 1e-6 ? 0 : angle
    }

    /// With a fixed ratio only one of the two sides of a corner can meet a guide, the nearer one.
    /// The other side follows from the ratio. Returns `delta` when there is no guide close by.
    private func snappedCorner(
        _ handle: CropHandle, of layer: FloatingLayer, by delta: CGSize, to targets: [CGRect]
    ) -> CGSize {
        var resized = layer
        resized.resize(handle, by: delta, keepRatio: true)
        let now = resized.point(of: handle), before = layer.point(of: handle)
        guides = SnapMath.snap(CGRect(origin: now, size: .zero), to: targets, tolerance: 6 / zoom)
        if guides.x != nil && guides.y != nil {
            if abs(guides.delta.width) <= abs(guides.delta.height) { guides.y = nil } else { guides.x = nil }
        }
        // From the middle to the corner, its signs say in which direction the layer grows.
        let half = CGSize(width: before.x - layer.center.x, height: before.y - layer.center.y)
        let growth: CGFloat
        if let x = guides.x {
            growth = (x - before.x) / (2 * half.width)
        } else if let y = guides.y {
            growth = (y - before.y) / (2 * half.height)
        } else {
            return delta
        }
        return CGSize(width: growth * 2 * half.width, height: growth * 2 * half.height)
    }

    // MARK: Autoscroll

    /// How far the view has to scroll per tick for a mouse at its edge, in points. `mouse` is in
    /// the window.
    private func autoscrollStep(_ mouse: CGPoint) -> CGSize {
        // What is moved or resized makes the image larger, so there is no end of it to stop at.
        // The image as it was before the drag is the measure then: a third of the view keeps
        // showing it, otherwise it gets lost and there is no way to drag anything back to it.
        let anchor: CGRect?
        switch drag {
        case .none, .compare, .layer(.rotate, _, _), .box(_, nil, _, _, _), .lift: return .zero
        case .layer(.move, _, _), .layer(.resize, _, _): anchor = toView(model.document.canvas)
        case .move(let id, let from, _, _):
            anchor = model.shape(id)?.growsCanvas == true ? toView(from.canvas) : nil
        default: anchor = nil
        }
        let mouse = convert(mouse, from: nil), frame = displayRect, edge: CGFloat = 28, fastest: CGFloat = 10
        func step(
            _ value: CGFloat, _ view: ClosedRange<CGFloat>, _ image: ClosedRange<CGFloat>, _ kept: ClosedRange<CGFloat>?
        ) -> CGFloat {
            let low = view.lowerBound, high = view.upperBound
            // How far it may go to either side.
            var back = max(0, low - image.lowerBound), ahead = max(0, image.upperBound - high)
            if let kept {
                let rest = min((high - low) / 3, kept.upperBound - kept.lowerBound)
                back = max(0, high - rest - kept.lowerBound)
                ahead = max(0, kept.upperBound - low - rest)
            }
            if value < low + edge { return -min(fastest, (low + edge - value) / 4, back) }
            if value > high - edge { return min(fastest, (value - high + edge) / 4, ahead) }
            return 0
        }
        return CGSize(
            width: step(mouse.x, bounds.minX...bounds.maxX, frame.minX...frame.maxX, anchor.map { $0.minX...$0.maxX }),
            height: step(mouse.y, bounds.minY...bounds.maxY, frame.minY...frame.maxY, anchor.map { $0.minY...$0.maxY }))
    }

    private func startAutoscroll() {
        guard autoscroll == nil else { return }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autoscrollTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoscroll = timer
    }

    func autoscrollTick() {
        guard let mouse = window.flatMap(heldMouse), var next = frozen else { return stopAutoscroll() }
        let step = autoscrollStep(mouse)
        guard step != .zero else { return stopAutoscroll() }
        next.center.x += step.width / next.zoom
        next.center.y += step.height / next.zoom
        frozen = next
        continueDrag(mouse)
        needsDisplay = true
    }

    private func stopAutoscroll() {
        autoscroll?.invalidate()
        autoscroll = nil
    }

    override func mouseUp(with event: NSEvent) {
        stopAutoscroll()
        // A click without a drag leaves nothing behind.
        if case .create(let id) = drag, let shape = model.shape(id),
           hypot(shape.end.x - shape.start.x, shape.end.y - shape.start.y) < 3 / zoom {
            model.undo()
        }
        if case .stroke(let id) = drag {
            if model.shape(id)?.kind == .eraser {
                model.document.rasterize([id])
            } else if case .highlighter = model.shape(id)?.kind, model.shape(id)?.points.count == 1 {
                model.undo()
            }
        }
        if case .layer(_, let from, _) = drag { model.recordLayerStep(from: from) }
        switch drag {
        case .create(let id), .stroke(let id), .move(let id, _, _, _):
            // Drawn: from here it is moved and resized. The eraser leaves nothing to do that with.
            if model.tool != .select, model.shape(id) != nil { model.tool = .select }
        // The sliders show the size it has now.
        case .box: model.select(model.selectedID)
        default: break
        }
        if case .compare = drag { model.onCompareChanged?(model.compare) }
        var newText: (origin: CGPoint, box: CGSize)?
        if case .textArea(let start) = drag {
            // A few points are a click with an unsteady hand.
            let area = pendingTextArea.flatMap { $0.width * zoom >= 12 ? $0 : nil }
            newText = (area?.origin ?? start, area?.size ?? .zero)
            pendingTextArea = nil
        }
        drag = .none
        guides = SnapMath.Result()
        // A zoomed view stays where the drag has scrolled it, a fitted one shows all of the image again.
        if let frozen, manual != nil { setViewport(frozen) }
        frozen = nil
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
        if let newText { beginText(at: newText.origin, box: newText.box, editing: nil) }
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

    private func beginText(at origin: CGPoint, box: CGSize, editing shape: Annotation?) {
        let size = (shape?.fontSize ?? model.fontSize) * zoom
        let field = NSTextField(string: shape?.text ?? "")
        field.font = Annotation.font(size: size)
        field.textColor = NSColor(cgColor: (shape?.color ?? model.color).cgColor)
        field.isBordered = false
        field.backgroundColor = NSColor.white.withAlphaComponent(0.25)
        field.placeholderString = "Text"
        field.delegate = self
        field.usesSingleLineMode = false
        // Always wraps, also without a box: then the field is wider than the text. Changed while
        // the field is edited, these two have no effect.
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        // The box around it is drawn by the canvas.
        field.focusRingType = .none
        if let shape {
            model.checkpoint()
            model.remove(shape.id)
        }
        editedShape = shape
        textOrigin = origin
        textBox = box
        textField = field
        addSubview(field)
        addFieldHandles()
        layoutTextField()
        window?.makeFirstResponder(field)
    }

    /// Puts the field over the place of the text, as high as what is written in it so far.
    private func layoutTextField() {
        guard let field = textField, let font = field.font else { return }
        let position = toView(textOrigin), line = ceil(font.pointSize * 1.25)
        // The field insets its text by 2 points, so the text doesn't jump when it is committed.
        let text = NSAttributedString(string: field.stringValue, attributes: [.font: font])
        // Without a box it is as wide as the text, with room for the next letter.
        let width = textBox.width > 0 ? textBox.width * zoom : max(font.pointSize * 3, text.size().width + font.pointSize)
        let needed = textBox.width > 0 ? Annotation.height(of: text, width: width) : text.size().height
        field.frame = NSRect(
            x: position.x - 2, y: position.y, width: width + 4, height: max(line, needed, textBox.height * zoom) + 2)
        let frame = field.frame.insetBy(dx: -1, dy: -1), shown = Self.handles(CropHandle.allCases, on: frame.size)
        for (handle, view) in fieldHandles {
            view.isHidden = !shown.contains(handle)
            let center = handle.point(in: frame)
            view.setFrameOrigin(CGPoint(x: center.x - TextHandleView.side / 2, y: center.y - TextHandleView.side / 2))
        }
        needsDisplay = true
    }

    private func addFieldHandles() {
        fieldHandles = CropHandle.allCases.filter { $0 != .move }.map { handle in
            let view = TextHandleView(
                onPress: { [weak self] in self?.pressFieldHandle(at: $0) },
                onDrag: { [weak self] in self?.dragFieldHandle(handle, to: $0) })
            addSubview(view)
            return (handle, view)
        }
    }

    private func pressFieldHandle(at mouse: CGPoint) {
        guard let field = textField else { return }
        // An empty text has the height of one line too.
        var shape = Annotation(
            kind: .text(field.stringValue.isEmpty ? " " : field.stringValue), start: textOrigin, end: textOrigin,
            fontSize: editedShape?.fontSize ?? model.fontSize)
        shape.box = textBox.width > 0 ? textBox : CGSize(width: (field.frame.width - 4) / zoom, height: 0)
        fieldPress = (shape, toImage(convert(mouse, from: nil)))
    }

    private func dragFieldHandle(_ handle: CropHandle, to mouse: CGPoint) {
        guard let fieldPress else { return }
        let point = toImage(convert(mouse, from: nil))
        var shape = fieldPress.shape
        shape.resizeText(
            handle, from: fieldPress.shape, by: moved(from: fieldPress.at, to: point, oneAxis: false))
        textOrigin = shape.start
        textBox = shape.box
        layoutTextField()
    }

    func controlTextDidChange(_ notification: Notification) {
        if let field = textField, let font = field.font, textBox.width <= 0 {
            // No space left up to the edge of the image: from here it wraps. Not when it starts so
            // close to the edge that only some letters would fit into a line.
            let room = model.document.canvas.maxX - textOrigin.x
            let width = NSAttributedString(string: field.stringValue, attributes: [.font: font]).size().width
            if width / zoom > room, room * zoom > font.pointSize * 4 { textBox = CGSize(width: room, height: 0) }
        }
        layoutTextField()
    }

    private func commitText() {
        guard let field = textField else { return }
        // Cleared first: removing the field ends its editing, which calls this again.
        textField = nil
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.removeFromSuperview()
        fieldHandles.forEach { $0.view.removeFromSuperview() }
        fieldHandles = []
        fieldPress = nil
        needsDisplay = true
        let edited = editedShape
        editedShape = nil
        guard !text.isEmpty else { return }
        var shape = edited ?? Annotation(
            kind: .text(text), start: textOrigin, end: textOrigin, color: model.color,
            lineWidth: model.lineWidth, fontSize: model.fontSize)
        shape.kind = .text(text)
        shape.box = textBox
        shape.start = textOrigin
        shape.end = textOrigin
        if edited == nil { model.checkpoint() }
        model.shapes.append(shape)
        model.select(shape.id)
        // As after drawing any other shape. Not when another tool was picked while writing.
        if model.tool == .text { model.tool = .select }
    }

    /// Esc in the text field gives up what was typed: a new text is not added, an edited one
    /// stays as it was. Without this the key travels on to the window, which closes the
    /// whole editor on Esc.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)), let field = textField else { return false }
        field.stringValue = editedShape?.text ?? ""
        if let editedShape {
            textOrigin = editedShape.start
            textBox = editedShape.box
        }
        commitText()
        window?.makeFirstResponder(self)
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        commitText()
        window?.makeFirstResponder(self)
    }

    // MARK: Paste and select all

    /// ⌘V: the image of the clipboard, as a layer over the part of the image which is in sight.
    /// An image pasted from the history "as text" or "as a file path" is understood too.
    @objc func paste(_ sender: Any?) {
        guard !loadingPaste else { return }
        guard let raw = TypeDetector.read(.general) else { return pasteFailed() }
        loadingPaste = true
        // Decoding a large image takes a moment.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var content = TypeDetector.resolve(raw)
            if let path = content?.text?.trimmingCharacters(in: .whitespacesAndNewlines), path.hasPrefix("/"),
               !path.contains("\n") {
                content = TypeDetector.resolve(.files([URL(fileURLWithPath: path)]))
            }
            let data = content.flatMap { $0.isText ? nil : $0.data }
            let image = Unchecked(value: data.flatMap(ImageCodec.decode))
            DispatchQueue.main.async {
                guard let self else { return }
                self.loadingPaste = false
                guard let image = image.value else { return self.pasteFailed() }
                let seen = self.displayRect.intersection(self.bounds)
                self.model.paste(image, at: self.toImage(CGPoint(x: seen.midX, y: seen.midY)))
                self.window?.makeFirstResponder(self)
            }
        }
    }

    private func pasteFailed() {
        NSSound.beep()
        model.error = "There is no image in the clipboard."
    }

    override func selectAll(_ sender: Any?) { model.selectAll() }

    // MARK: Keys

    /// Steps back one thing at a time: the crop frame, then the selection, then the window
    /// (which asks first when there are changes).
    func escape() {
        if model.tool == .crop { model.tool = .select }
        else if model.layer != nil { model.cancelLayer() }
        else if model.selection != nil { model.selection = nil }
        else if model.selectedID != nil { model.select(nil) }
        else { window?.performClose(nil) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        guard modifiers == .command, frozen == nil else { return super.performKeyEquivalent(with: event) }
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        switch event.charactersIgnoringModifiers {
        case "+", "=": zoom(by: 1.25, around: middle)
        case "-": zoom(by: 0.8, around: middle)
        case "0": zoomToFit()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    /// Arrow keys: 1 pixel, with Shift 10.
    private func nudge(_ x: CGFloat, _ y: CGFloat, _ event: NSEvent) {
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        let delta = CGSize(width: x * step, height: y * step)
        model.liftSelection()
        if let before = model.layer {
            var layer = before
            layer.center.x += delta.width
            layer.center.y += delta.height
            model.setLayer(layer)
            // A key which is held down is one step.
            if !event.isARepeat { model.recordLayerStep(from: before) }
        } else if let id = model.selectedID, let shape = model.shape(id) {
            if !event.isARepeat { model.checkpoint() }
            var next = model.document
            guard let index = next.shapes.firstIndex(where: { $0.id == id }) else { return }
            next.shapes[index].move(by: delta)
            if shape.growsCanvas { next.expand(toInclude: next.shapes[index].bounds) }
            model.document = next
        }
    }

    override func keyDown(with event: NSEvent) {
        // The mouse holds something: a key which changes it now would be lost with the next move.
        guard frozen == nil else { return }
        switch Int(event.keyCode) {
        case kVK_Delete, kVK_ForwardDelete:
            model.deleteSelected()
        case kVK_Return where model.tool == .crop, kVK_ANSI_KeypadEnter where model.tool == .crop:
            model.applyCrop()
        case kVK_Return where model.layer != nil, kVK_ANSI_KeypadEnter where model.layer != nil:
            model.placeLayer()
        case kVK_Escape:
            escape()
        case kVK_LeftArrow: nudge(-1, 0, event)
        case kVK_RightArrow: nudge(1, 0, event)
        case kVK_UpArrow: nudge(0, -1, event)
        case kVK_DownArrow: nudge(0, 1, event)
        default:
            let modifiers = event.modifierFlags.intersection([.command, .option, .control])
            let key = event.charactersIgnoringModifiers?.lowercased()
            if modifiers == .control, key == "a" {
                model.selectAll()
            } else if modifiers.isEmpty, let tool = EditorTool.allCases.first(where: { $0.key == key }) {
                model.tool = tool
            } else {
                super.keyDown(with: event)
            }
        }
    }
}
