import AppKit

/// A colour which can be compared and sent between threads.
public struct RGBA: Equatable, Codable, Sendable {
    public var red, green, blue, alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let red = RGBA(red: 1, green: 0.23, blue: 0.19)

    /// Colours of highlighter pens, the classic ones first.
    public static let highlighters: [(name: String, color: RGBA)] = [
        ("Yellow", RGBA(red: 1, green: 0.92, blue: 0)),
        ("Pink", RGBA(red: 1, green: 0.2, blue: 0.65)),
        ("Green", RGBA(red: 0.2, green: 0.95, blue: 0.25)),
        ("Blue", RGBA(red: 0.1, green: 0.75, blue: 1)),
        ("Orange", RGBA(red: 1, green: 0.55, blue: 0)),
        ("Purple", RGBA(red: 0.65, green: 0.35, blue: 1)),
    ]

    /// Dark enough for white letters on it.
    var isDark: Bool { 0.299 * red + 0.587 * green + 0.114 * blue < 0.65 }

    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

/// One thing drawn over an image in the editor. Coordinates are pixels of the original image
/// with the origin in the top left corner, so a later crop doesn't move anything.
public struct Annotation: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case line, arrow, rectangle, oval
        case text(String)
        /// A translucent stroke along `points`.
        case highlighter
        /// Hides what is under it: a box, or with `brush` a stroke along `points`.
        case redact(Redaction, brush: Bool)
        /// A numbered circle around `start`.
        case badge(Int)
        /// A mark in a circle around `start`.
        case stamp(Stamp)
        /// Dims and blurs everything around its box (or the ellipse in it).
        case spotlight(ellipse: Bool)
        /// Makes transparent: a stroke along `points`, or its box when there are none. Lives only
        /// while it is drawn, then it is painted into the picture.
        case eraser
    }

    public enum Redaction: Equatable, Sendable {
        case pixelate, blur
    }

    public enum Stamp: CaseIterable, Equatable, Sendable {
        case check, cross, exclamation

        var color: RGBA {
            switch self {
            case .check: RGBA(red: 0.16, green: 0.65, blue: 0.27)
            case .cross: RGBA(red: 0.86, green: 0.15, blue: 0.15)
            case .exclamation: RGBA(red: 0.95, green: 0.55, blue: 0.05)
            }
        }
    }

    public var id = UUID()
    public var kind: Kind
    /// For text: its top left corner (`end` is not used).
    public var start: CGPoint
    public var end: CGPoint
    public var color: RGBA
    public var lineWidth: CGFloat
    public var fontSize: CGFloat
    /// The way of the mouse, for the kinds which are strokes.
    public var points: [CGPoint] = []
    /// Text: the rectangle it is written in. Lines wrap at its width; it gets higher when the text
    /// needs more room than that. Zero = no rectangle, as wide as the text is.
    public var box = CGSize.zero
    /// Box of a redaction: rotation around its middle, in radians, clockwise. `start` and `end`
    /// are the corners without it.
    public var angle: CGFloat = 0
    /// Strength of an effect in pixels: the side of a block, or the radius of the blur.
    public var amount: CGFloat = 0
    /// Spotlight: 0 = full effect right at the border, 1 = it grows up to the farthest corner.
    public var gradient: CGFloat = 0
    /// Spotlight: how dark it gets around, from 0 to 1.
    public var dim: CGFloat = 0
    /// Spotlight: a line around the area.
    public var border = false

    public init(
        kind: Kind, start: CGPoint, end: CGPoint, color: RGBA = .red, lineWidth: CGFloat = 4,
        fontSize: CGFloat = 32
    ) {
        self.kind = kind
        self.start = start
        self.end = end
        self.color = color
        self.lineWidth = lineWidth
        self.fontSize = fontSize
    }

    public var text: String? {
        if case .text(let text) = kind { return text }
        return nil
    }

    public static func font(size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }

    var attributedText: NSAttributedString? {
        text.map {
            NSAttributedString(string: $0, attributes: [
                .font: Self.font(size: fontSize),
                .foregroundColor: NSColor(cgColor: color.cgColor) ?? .red,
            ])
        }
    }

    /// The area the shape covers, including the thickness of its line.
    public var bounds: CGRect {
        if let attributedText {
            guard box.width > 0 else { return CGRect(origin: start, size: attributedText.size()) }
            let needed = Self.height(of: attributedText, width: box.width)
            return CGRect(x: start.x, y: start.y, width: box.width, height: max(box.height, needed))
        }
        switch kind {
        case .badge, .stamp:
            let side = fontSize * 1.5
            return CGRect(x: start.x - side / 2, y: start.y - side / 2, width: side, height: side)
        case .redact(_, brush: false):
            guard angle != 0 else { return frame }
            let corners = [CropHandle.topLeft, .topRight, .bottomRight, .bottomLeft].map { point(of: $0) }
            let xs = corners.map(\.x), ys = corners.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        case .spotlight:
            return frame
        case .arrow:
            return frame.insetBy(dx: -headLength / 2, dy: -headLength / 2)
        default:
            guard let first = points.first else { return frame.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2) }
            var low = first, high = first
            for point in points {
                low = CGPoint(x: min(low.x, point.x), y: min(low.y, point.y))
                high = CGPoint(x: max(high.x, point.x), y: max(high.y, point.y))
            }
            return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
                .insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        }
    }

    /// The area whose pixels the shape changes.
    func reach(in canvas: CGRect) -> CGRect {
        if case .spotlight = kind { return canvas }
        return bounds
    }

    var headLength: CGFloat { max(lineWidth * 4, 10) }

    /// Shapes made of two points, which can be dragged one by one.
    public var hasEndpoints: Bool {
        switch kind {
        case .line, .arrow, .rectangle, .oval, .redact(_, brush: false), .spotlight: true
        default: false
        }
    }

    /// Shapes which can be rotated.
    public var isRotatable: Bool {
        if case .redact(_, brush: false) = kind { return true }
        return false
    }

    /// What can be resized with handles around it: everything but lines, which have their two
    /// ends, and texts, whose box changes how they wrap.
    public var hasHandles: Bool {
        switch kind {
        case .line, .arrow, .text, .eraser: false
        default: true
        }
    }

    public var handles: [CropHandle] {
        guard hasHandles else { return [] }
        return CropHandle.allCases.filter {
            if $0 == .move { return false }
            switch kind {
            // Always round.
            case .badge, .stamp: return $0.isCorner
            // A straight stroke can only get longer.
            case .highlighter, .redact(_, brush: true):
                let box = handleBox.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
                return (box.width >= 1 || !$0.movesX) && (box.height >= 1 || !$0.movesY)
            default: return true
            }
        }
    }

    /// The box with the handles, before its rotation.
    private var handleBox: CGRect {
        switch kind {
        case .rectangle, .oval, .redact(_, brush: false), .spotlight: frame
        default: bounds
        }
    }

    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    /// Turns an offset from the middle by `angle`.
    private static func rotate(_ offset: CGSize, by angle: CGFloat) -> CGSize {
        CGSize(
            width: offset.width * cos(angle) - offset.height * sin(angle),
            height: offset.width * sin(angle) + offset.height * cos(angle))
    }

    /// Where a handle of the rotated box is.
    public func point(of handle: CropHandle) -> CGPoint {
        let flat = handle.point(in: handleBox)
        if angle == 0 { return flat }
        let offset = Self.rotate(CGSize(width: flat.x - center.x, height: flat.y - center.y), by: angle)
        return CGPoint(x: center.x + offset.width, y: center.y + offset.height)
    }

    /// The shape after one of its handles was dragged, the opposite side stays. `from` is the
    /// shape before.
    public mutating func resize(_ handle: CropHandle, from: Annotation, by delta: CGSize, keepRatio: Bool) {
        let endless = CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)
        switch kind {
        case .badge, .stamp:
            let box = CropMath.drag(from.bounds, handle: handle, by: delta, in: endless, ratio: 1)
            fontSize = box.width / 1.5
            start = CGPoint(x: box.midX, y: box.midY)
            end = start
        case .highlighter, .redact(_, brush: true):
            // The way of the mouse is stretched, the thickness stays.
            let inset = from.lineWidth / 2, old = from.bounds.insetBy(dx: inset, dy: inset)
            let ratio = keepRatio && old.width >= 1 && old.height >= 1 ? old.width / old.height : nil
            let box = CropMath.drag(old, handle: handle, by: delta, in: endless, ratio: ratio)
            let scaleX = old.width >= 1 ? box.width / old.width : 1
            let scaleY = old.height >= 1 ? box.height / old.height : 1
            points = from.points.map {
                CGPoint(
                    x: old.width >= 1 ? box.minX + ($0.x - old.minX) * scaleX : $0.x,
                    y: old.height >= 1 ? box.minY + ($0.y - old.minY) * scaleY : $0.y)
            }
        default:
            resizeBox(handle, from: from, by: delta, keepRatio: keepRatio)
        }
    }

    private mutating func resizeBox(_ handle: CropHandle, from: Annotation, by delta: CGSize, keepRatio: Bool) {
        let old = from.frame, endless = CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)
        guard old.width > 0, old.height > 0 else { return }
        let rect = CropMath.drag(
            old, handle: handle, by: Self.rotate(delta, by: -from.angle), in: endless,
            ratio: keepRatio ? old.width / old.height : nil)
        // The middle has moved along the rotated sides, and the box turns around the new one.
        let offset = Self.rotate(
            CGSize(width: rect.midX - old.midX, height: rect.midY - old.midY), by: from.angle)
        let x = old.midX + offset.width, y = old.midY + offset.height
        start = CGPoint(x: x - rect.width / 2, y: y - rect.height / 2)
        end = CGPoint(x: x + rect.width / 2, y: y + rect.height / 2)
    }

    /// Shapes which would make the canvas larger when they are moved over its edge. An effect
    /// has nothing to show there.
    public var growsCanvas: Bool {
        switch kind {
        case .redact, .spotlight, .eraser: false
        default: true
        }
    }

    public static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin])
            .height.rounded(.up)
    }

    /// The rectangle of a text after one of its handles was dragged. `from` is the shape before.
    public mutating func resizeText(_ handle: CropHandle, from: Annotation, by delta: CGSize) {
        let old = from.bounds, endless = CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)
        let rect = CropMath.drag(old, handle: handle, by: delta, in: endless, ratio: nil)
        start = rect.origin
        // Only the width was meant: the height keeps following the text.
        box = CGSize(width: rect.width, height: handle.movesY ? rect.height : from.box.height)
        // No lower than the text: then the bottom has to stay where it was, not move down.
        if [.topLeft, .top, .topRight].contains(handle) { start.y = old.maxY - bounds.height }
    }

    /// The box between `start` and `end`.
    public var frame: CGRect {
        CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    public func contains(_ point: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case .line, .arrow:
            return Self.distance(point, from: start, to: end) <= lineWidth / 2 + tolerance
        case .highlighter, .redact(_, brush: true), .eraser:
            return zip(points, points.dropFirst().isEmpty ? points[...] : points.dropFirst()).contains {
                Self.distance(point, from: $0, to: $1) <= lineWidth / 2 + tolerance
            }
        case .oval, .spotlight(ellipse: true):
            let room = (kind == .oval ? lineWidth / 2 : 0) + tolerance
            return hypot(
                (point.x - center.x) / max(1, frame.width / 2 + room),
                (point.y - center.y) / max(1, frame.height / 2 + room)) <= 1
        case .redact(_, brush: false):
            let offset = Self.rotate(CGSize(width: point.x - center.x, height: point.y - center.y), by: -angle)
            return frame.insetBy(dx: -tolerance, dy: -tolerance)
                .contains(CGPoint(x: center.x + offset.width, y: center.y + offset.height))
        case .rectangle, .spotlight, .text, .badge, .stamp:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    /// Like `contains`, but only where something of the shape can be seen: the inside of a frame
    /// or a spotlight is not it.
    func isVisible(at point: CGPoint, tolerance: CGFloat) -> Bool {
        guard contains(point, tolerance: tolerance) else { return false }
        let inner: CGRect
        switch kind {
        case .rectangle, .oval: inner = frame.insetBy(dx: lineWidth / 2 + tolerance, dy: lineWidth / 2 + tolerance)
        case .spotlight: inner = frame.insetBy(dx: tolerance, dy: tolerance)
        default: return true
        }
        // Too small to have an inside.
        if inner.isNull || inner.width <= 0 || inner.height <= 0 { return true }
        switch kind {
        case .oval, .spotlight(ellipse: true):
            return hypot((point.x - center.x) / (inner.width / 2), (point.y - center.y) / (inner.height / 2)) >= 1
        default: return !inner.contains(point)
        }
    }

    public mutating func move(by delta: CGSize) {
        start.x += delta.width
        start.y += delta.height
        end.x += delta.width
        end.y += delta.height
        for index in points.indices {
            points[index].x += delta.width
            points[index].y += delta.height
        }
    }

    private static func distance(_ point: CGPoint, from start: CGPoint, to end: CGPoint) -> CGFloat {
        let dx = end.x - start.x, dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        let position = lengthSquared == 0
            ? 0 : min(1, max(0, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        return hypot(point.x - (start.x + position * dx), point.y - (start.y + position * dy))
    }
}

public enum ShapeRenderer {
    /// Draws the picture with its shapes into the current graphics context, which must be flipped
    /// (origin top left) and scaled so that one unit is one pixel of the image. Used by the editor
    /// and for the saved file.
    public static func draw(_ document: ImageDocument, cache: EffectCache) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // Effects replace pixels and the eraser removes them. In a layer of its own this can only
        // touch the picture, not what the window shows behind it.
        let needsLayer = document.shapes.contains { !$0.growsCanvas }
        context.saveGState()
        context.clip(to: document.canvas)
        if needsLayer { context.beginTransparencyLayer(auxiliaryInfo: nil) }
        draw(document.image, in: document.frame, context)
        for index in document.shapes.indices {
            context.saveGState()
            draw(document.shapes[index], context) { cache.patch(at: index, of: document) }
            context.restoreGState()
        }
        if needsLayer { context.endTransparencyLayer() }
        context.restoreGState()
    }

    /// The context is flipped, so an image has to be turned to stand upright.
    public static func draw(_ image: CGImage, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private static func draw(
        _ shape: Annotation, _ context: CGContext, patch: () -> (image: CGImage, area: CGRect)?
    ) {
        context.setStrokeColor(shape.color.cgColor)
        context.setFillColor(shape.color.cgColor)
        context.setLineWidth(shape.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch shape.kind {
        case .line:
            context.strokeLineSegments(between: [shape.start, shape.end])
        case .arrow:
            drawArrow(shape, context)
        case .rectangle:
            context.stroke(shape.frame)
        case .oval:
            context.strokeEllipse(in: shape.frame)
        case .text:
            if shape.box.width > 0 {
                shape.attributedText?.draw(with: shape.bounds, options: [.usesLineFragmentOrigin])
            } else {
                shape.attributedText?.draw(at: shape.start)
            }
        case .highlighter:
            // One path, so the stroke doesn't get darker where it crosses itself.
            context.setAlpha(0.35)
            context.setLineCap(.butt)
            addStroke(shape.points, context)
            context.strokePath()
        case .redact(_, let brush):
            guard let patch = patch() else { return }
            if brush {
                addStroke(shape.points, context)
                context.replacePathWithStrokedPath()
                context.clip()
            } else {
                context.addLines(
                    between: [CropHandle.topLeft, .topRight, .bottomRight, .bottomLeft].map { shape.point(of: $0) })
                context.closePath()
                context.clip()
            }
            // Replaces the pixels. Painted over them, a half transparent result would let the
            // hidden ones shine through.
            context.setBlendMode(.copy)
            draw(patch.image, in: patch.area, context)
        case .badge(let number):
            context.fillEllipse(in: shape.bounds)
            let text = NSAttributedString(string: "\(number)", attributes: [
                // Three digits still fit into the circle.
                .font: NSFont.systemFont(ofSize: shape.fontSize * (number > 99 ? 0.65 : 0.9), weight: .bold),
                .foregroundColor: shape.color.isDark ? NSColor.white : .black,
            ])
            let size = text.size()
            text.draw(at: CGPoint(x: shape.start.x - size.width / 2, y: shape.start.y - size.height / 2))
        case .stamp(let stamp):
            drawStamp(stamp, in: shape.bounds, context)
        case .spotlight(let ellipse):
            guard let patch = patch() else { return }
            context.saveGState()
            context.addRect(patch.area)
            if ellipse { context.addEllipse(in: shape.frame) } else { context.addRect(shape.frame) }
            context.clip(using: .evenOdd)
            context.setBlendMode(.copy)
            draw(patch.image, in: patch.area, context)
            context.restoreGState()
            guard shape.border else { return }
            if ellipse { context.strokeEllipse(in: shape.frame) } else { context.stroke(shape.frame) }
        case .eraser:
            context.setBlendMode(.clear)
            if shape.points.isEmpty {
                context.fill(shape.frame)
            } else {
                addStroke(shape.points, context)
                context.strokePath()
            }
        }
    }

    /// A single point becomes a dot. It needs some length, a window draws nothing without it.
    private static func addStroke(_ points: [CGPoint], _ context: CGContext) {
        guard let first = points.first else { return }
        context.move(to: first)
        if points.count == 1 { context.addLine(to: CGPoint(x: first.x + 0.1, y: first.y)) }
        for point in points.dropFirst() { context.addLine(to: point) }
    }

    private static func drawStamp(_ stamp: Annotation.Stamp, in box: CGRect, _ context: CGContext) {
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
        }
        context.setFillColor(stamp.color.cgColor)
        context.fillEllipse(in: box)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(box.width * 0.12)
        switch stamp {
        case .check: context.addLines(between: [at(0.28, 0.53), at(0.44, 0.69), at(0.73, 0.35)])
        case .cross:
            context.addLines(between: [at(0.33, 0.33), at(0.67, 0.67)])
            context.addLines(between: [at(0.67, 0.33), at(0.33, 0.67)])
        case .exclamation:
            context.addLines(between: [at(0.5, 0.25), at(0.5, 0.55)])
            // A circle and not a line without length: a window doesn't draw such a line, only a bitmap does.
            let dot = box.width * 0.15
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.strokePath()
            context.fillEllipse(in: CGRect(
                x: box.midX - dot / 2, y: at(0.5, 0.75).y - dot / 2, width: dot, height: dot))
        }
        context.strokePath()
    }

    /// The image with the shapes painted into it, cut to `crop` (pixels, origin top left).
    public static func flatten(_ image: CGImage, shapes: [Annotation], crop: CGRect?) -> CGImage? {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return ImageDocument(
            image: image, canvas: (crop ?? full).integral.intersection(full), shapes: shapes).flatten()
    }

    private static func drawArrow(_ shape: Annotation, _ context: CGContext) {
        let dx = shape.end.x - shape.start.x, dy = shape.end.y - shape.start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let head = min(length, shape.headLength)
        let ux = dx / length, uy = dy / length
        let base = CGPoint(x: shape.end.x - ux * head, y: shape.end.y - uy * head)
        context.strokeLineSegments(between: [shape.start, base])
        context.move(to: shape.end)
        context.addLine(to: CGPoint(x: base.x - uy * head / 2, y: base.y + ux * head / 2))
        context.addLine(to: CGPoint(x: base.x + uy * head / 2, y: base.y - ux * head / 2))
        context.closePath()
        context.fillPath()
    }
}

public enum CropHandle: CaseIterable, Sendable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, move

    /// Where the handle sits on a frame. Coordinates grow to the right and down.
    public func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: rect.minX, y: rect.minY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .move: CGPoint(x: rect.midX, y: rect.midY)
        }
    }

    /// Whether dragging the handle moves a vertical (x) or a horizontal (y) side.
    public var movesX: Bool { self != .top && self != .bottom }
    public var movesY: Bool { self != .left && self != .right }
    public var isCorner: Bool { movesX && movesY && self != .move }
}

public enum CropMath {
    public static let minSide: CGFloat = 8

    /// The crop frame after dragging one of its handles by `delta`, kept inside `bounds`.
    /// `ratio` (width / height) is kept when given; nil lets every side move on its own.
    public static func drag(
        _ rect: CGRect, handle: CropHandle, by delta: CGSize, in bounds: CGRect, ratio: CGFloat?
    ) -> CGRect {
        if handle == .move {
            var moved = rect.offsetBy(dx: delta.width, dy: delta.height)
            moved.origin.x = min(max(moved.minX, bounds.minX), bounds.maxX - moved.width)
            moved.origin.y = min(max(moved.minY, bounds.minY), bounds.maxY - moved.height)
            return moved
        }
        let left = [.topLeft, .left, .bottomLeft].contains(handle)
        let right = [.topRight, .right, .bottomRight].contains(handle)
        let top = [.topLeft, .top, .topRight].contains(handle)
        let bottom = [.bottomLeft, .bottom, .bottomRight].contains(handle)

        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if left { minX = min(max(minX + delta.width, bounds.minX), maxX - minSide) }
        if right { maxX = max(min(maxX + delta.width, bounds.maxX), minX + minSide) }
        if top { minY = min(max(minY + delta.height, bounds.minY), maxY - minSide) }
        if bottom { maxY = max(min(maxY + delta.height, bounds.maxY), minY + minSide) }
        var width = maxX - minX, height = maxY - minY
        guard let ratio, ratio > 0 else { return CGRect(x: minX, y: minY, width: width, height: height) }

        if (left || right) && (top || bottom) {
            // A corner follows the larger of the two movements.
            if width / ratio >= height { height = width / ratio } else { width = height * ratio }
        } else if left || right {
            height = width / ratio
        } else {
            width = height * ratio
        }
        // The opposite side stays where it was; an edge handle grows around the middle.
        let anchorX = left ? rect.maxX : right ? rect.minX : rect.midX
        let anchorY = top ? rect.maxY : bottom ? rect.minY : rect.midY
        let roomX = left ? anchorX - bounds.minX : right ? bounds.maxX - anchorX
            : 2 * min(anchorX - bounds.minX, bounds.maxX - anchorX)
        let roomY = top ? anchorY - bounds.minY : bottom ? bounds.maxY - anchorY
            : 2 * min(anchorY - bounds.minY, bounds.maxY - anchorY)
        let fit = min(1, roomX / width, roomY / height)
        width *= fit
        height *= fit
        // No room for the smallest frame of this ratio: the frame stays as it was. Making it
        // larger again would push it out of the bounds.
        guard min(width, height) >= minSide else { return rect }
        return CGRect(
            x: left ? anchorX - width : right ? anchorX : anchorX - width / 2,
            y: top ? anchorY - height : bottom ? anchorY : anchorY - height / 2,
            width: width, height: height)
    }
}
