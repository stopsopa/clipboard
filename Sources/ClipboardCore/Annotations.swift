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

    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

/// One thing drawn over an image in the editor. Coordinates are pixels of the original image
/// with the origin in the top left corner, so a later crop doesn't move anything.
public struct Annotation: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case line, arrow, rectangle, oval
        case text(String)
    }

    public var id = UUID()
    public var kind: Kind
    /// For text: its top left corner (`end` is not used).
    public var start: CGPoint
    public var end: CGPoint
    public var color: RGBA
    public var lineWidth: CGFloat
    public var fontSize: CGFloat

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
        if let attributedText { return CGRect(origin: start, size: attributedText.size()) }
        return frame.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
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
            return distanceToSegment(point) <= lineWidth / 2 + tolerance
        case .rectangle, .oval, .text:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
    }

    public mutating func move(by delta: CGSize) {
        start.x += delta.width
        start.y += delta.height
        end.x += delta.width
        end.y += delta.height
    }

    private func distanceToSegment(_ point: CGPoint) -> CGFloat {
        let dx = end.x - start.x, dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        let position = lengthSquared == 0
            ? 0 : min(1, max(0, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        return hypot(point.x - (start.x + position * dx), point.y - (start.y + position * dy))
    }
}

public enum ShapeRenderer {
    /// Draws into the current graphics context, which must be flipped (origin top left) and
    /// scaled so that one unit is one pixel of the image. Used by the editor and by `flatten`.
    public static func draw(_ shapes: [Annotation]) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for shape in shapes {
            context.saveGState()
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
                shape.attributedText?.draw(at: shape.start)
            }
            context.restoreGState()
        }
    }

    /// The image with the shapes painted into it, cut to `crop` (pixels, origin top left).
    public static func flatten(_ image: CGImage, shapes: [Annotation], crop: CGRect?) -> CGImage? {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let area = (crop ?? full).integral.intersection(full)
        guard area.width >= 1, area.height >= 1,
              let context = ImageCodec.context(width: Int(area.width), height: Int(area.height))
        else { return nil }

        // From here the origin is the top left corner of the original image.
        context.translateBy(x: 0, y: area.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -area.minX, y: -area.minY)

        context.saveGState()
        context.translateBy(x: 0, y: full.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: full)
        context.restoreGState()

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(shapes)
        NSGraphicsContext.current = previous
        return context.makeImage()
    }

    private static func drawArrow(_ shape: Annotation, _ context: CGContext) {
        let dx = shape.end.x - shape.start.x, dy = shape.end.y - shape.start.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }
        let head = min(length, max(shape.lineWidth * 4, 10))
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
