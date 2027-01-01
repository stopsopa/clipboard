import AppKit

/*
 What the image editor edits, without any UI: the picture, the area which is kept and the shapes
 drawn over it (`ImageDocument`), a picture which is being placed on it (`FloatingLayer`) and
 the alignment of things which are moved (`SnapMath`).

 The idea behind it: coordinates never move. The picture has a place (`frame`) in an endless
 plane and the kept area (`canvas`) is a rectangle in the same plane, so joining images on the
 left side only makes the canvas reach below zero and no shape has to be shifted. Where the
 canvas is larger than the picture it is transparent. The same code draws the editor window and
 the saved file, so both always look the same.
 */

/// The picture, its kept area and its shapes. A value: undo keeps copies of it, which is
/// cheap, because the bitmap is shared until something is painted into it.
public struct ImageDocument: @unchecked Sendable {
    public var image: CGImage
    /// Where the picture lies.
    public var frame: CGRect
    /// The kept area. Always whole pixels.
    public var canvas: CGRect
    public var shapes: [Annotation]

    public init(image: CGImage, canvas: CGRect? = nil, shapes: [Annotation] = []) {
        self.image = image
        frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        self.canvas = canvas ?? frame
        self.shapes = shapes
    }

    /// Protects the memory: dragging a corner far away must not ask for a bitmap of gigabytes.
    public static func fits(_ area: CGRect) -> Bool {
        max(area.width, area.height) <= 20_000 && area.width * area.height <= 120_000_000
    }

    // MARK: Drawing

    /// A bitmap of `area` with the picture and all shapes, made smaller by `scale`.
    public func render(_ area: CGRect, scale: CGFloat = 1, cache: EffectCache = EffectCache()) -> CGImage? {
        Self.paint(area, scale: scale) { _ in ShapeRenderer.draw(self, cache: cache) }
    }

    public func flatten() -> CGImage? { render(canvas) }

    /// Runs `draw` in a bitmap of `area`, with the coordinates of the document (origin top left).
    private static func paint(_ area: CGRect, scale: CGFloat = 1, _ draw: (CGContext) -> Void) -> CGImage? {
        guard area.width >= 1, area.height >= 1 else { return nil }
        let width = max(1, Int((area.width * scale).rounded())), height = max(1, Int((area.height * scale).rounded()))
        guard let context = ImageCodec.context(width: width, height: height) else { return nil }
        context.scaleBy(x: CGFloat(width) / area.width, y: CGFloat(height) / area.height)
        context.translateBy(x: 0, y: area.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -area.minX, y: -area.minY)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(context)
        NSGraphicsContext.current = previous
        return context.makeImage()
    }

    // MARK: Picking

    /// The shape a click at `point` means:
    /// 1. the topmost one which can be seen there
    /// 2. one whose inside is there: the selected one, otherwise the smallest. So a large frame or
    ///    spotlight is picked with a click anywhere in it, and hides nothing that is inside
    public func shape(at point: CGPoint, tolerance: CGFloat, selected: UUID?) -> Annotation? {
        if let visible = shapes.last(where: { $0.isVisible(at: point, tolerance: tolerance) }) { return visible }
        let around = shapes.filter { $0.contains(point, tolerance: tolerance) }
        return around.first { $0.id == selected }
            ?? around.min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    // MARK: Canvas

    /// Makes the canvas reach around `rect`. Pixels hidden by an earlier crop stay hidden.
    public mutating func expand(toInclude rect: CGRect) {
        let larger = canvas.union(rect.integral)
        guard larger != canvas, Self.fits(larger) else { return }
        if !canvas.contains(frame) {
            let kept = frame.intersection(canvas)
            let part = kept.isEmpty ? nil : image.cropping(to: kept.offsetBy(dx: -frame.minX, dy: -frame.minY))
            guard let part else { return }
            image = part
            frame = kept
        }
        canvas = larger
    }

    // MARK: Painting into the picture

    /// Turns shapes into pixels. Shapes below them which they touch go along, otherwise
    /// the order of what lies over what would change.
    public mutating func rasterize(_ ids: Set<UUID>) {
        var chosen: [Annotation] = []
        var rest: [Annotation] = []
        for shape in shapes.reversed() {
            let reach = shape.reach(in: canvas)
            if ids.contains(shape.id) || chosen.contains(where: { $0.reach(in: canvas).intersects(reach) }) {
                chosen.insert(shape, at: 0)
            } else {
                rest.insert(shape, at: 0)
            }
        }
        guard !chosen.isEmpty else { return }
        var painted = self
        painted.shapes = chosen
        guard let result = painted.flatten() else { return }
        image = result
        frame = canvas
        shapes = rest
    }

    private mutating func rasterize(touching rect: CGRect) {
        rasterize(Set(shapes.filter { $0.reach(in: canvas).intersects(rect) }.map(\.id)))
    }

    /// Makes an area transparent.
    public mutating func clear(_ rect: CGRect) {
        let eraser = Annotation(
            kind: .eraser, start: rect.origin, end: CGPoint(x: rect.maxX, y: rect.maxY), lineWidth: 0)
        shapes.append(eraser)
        rasterize([eraser.id])
    }

    /// Takes an area out as a layer of its own. `copy` leaves the pixels where they are.
    public mutating func lift(_ rect: CGRect, copy: Bool) -> FloatingLayer? {
        let area = rect.integral.intersection(canvas)
        guard !area.isEmpty, let part = render(area) else { return nil }
        if !copy { clear(area) }
        var layer = FloatingLayer(image: part, center: CGPoint(x: area.midX, y: area.midY), isNew: copy)
        layer.isEverything = !copy && isBlank
        return layer
    }

    /// True when nothing can be seen in it.
    private var isBlank: Bool {
        guard let image = flatten(),
              let context = ImageCodec.context(width: image.width, height: image.height) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return false }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        for y in 0..<image.height {
            let row = bytes + y * context.bytesPerRow
            for x in 0..<image.width where row[x * 4 + 3] != 0 { return false }
        }
        return true
    }

    /// The canvas with a layer on it: it reaches around both. When the layer is all there is, the
    /// canvas fits it tightly, also when the layer gets smaller than the canvas was.
    public func canvas(with layer: FloatingLayer) -> CGRect {
        layer.isEverything ? layer.pixelBounds : canvas.union(layer.pixelBounds)
    }

    /// Paints a layer into the picture, the canvas grows around it.
    public mutating func embed(_ layer: FloatingLayer) {
        let area = canvas(with: layer)
        guard Self.fits(area) else { return }
        // The layer covers what is under it, shapes too. The others stay objects.
        rasterize(touching: layer.bounds)
        var base = self
        base.shapes = []
        guard let result = Self.paint(area, { context in
            ShapeRenderer.draw(base, cache: EffectCache())
            layer.draw(in: context)
        }) else { return }
        image = result
        frame = area
        canvas = area
    }

    // MARK: Orientation

    /// Mirrors or turns everything. Texts, badges and stamps move along but stay readable.
    public mutating func turn(_ turn: ImageTurn) {
        guard let turned = ImageCodec.turned(image, turn) else { return }
        let old = canvas
        func map(_ point: CGPoint) -> CGPoint {
            switch turn {
            case .flipHorizontal: CGPoint(x: old.minX + old.maxX - point.x, y: point.y)
            case .flipVertical: CGPoint(x: point.x, y: old.minY + old.maxY - point.y)
            case .clockwise: CGPoint(x: old.minX + old.maxY - point.y, y: old.minY + point.x - old.minX)
            case .counterclockwise: CGPoint(x: old.minX + point.y - old.minY, y: old.minY + old.maxX - point.x)
            }
        }
        func map(_ rect: CGRect) -> CGRect {
            let a = map(rect.origin), b = map(CGPoint(x: rect.maxX, y: rect.maxY))
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        }
        image = turned
        frame = map(frame)
        canvas = map(canvas)
        for index in shapes.indices {
            if shapes[index].text != nil {
                let box = shapes[index].bounds, center = map(CGPoint(x: box.midX, y: box.midY))
                shapes[index].start = CGPoint(x: center.x - box.width / 2, y: center.y - box.height / 2)
                shapes[index].end = shapes[index].start
            } else {
                shapes[index].start = map(shapes[index].start)
                shapes[index].end = map(shapes[index].end)
                shapes[index].points = shapes[index].points.map { map($0) }
                // A quarter turn has swapped the sides already.
                if turn == .flipHorizontal || turn == .flipVertical { shapes[index].angle.negate() }
            }
        }
    }
}

/// A picture on its way into the document: pasted, or taken out of it with a selection. It can
/// be moved, resized, clipped, rotated and blurred without loss until it is embedded.
public struct FloatingLayer: @unchecked Sendable {
    public private(set) var image: CGImage
    /// The part of `image` which is shown, in its pixels.
    public private(set) var clip: CGRect
    public var center: CGPoint
    /// Size of the shown part in the document.
    public private(set) var size: CGSize
    /// In radians, clockwise.
    public var angle: CGFloat = 0
    public private(set) var blur: CGFloat = 0
    /// Pasted or copied: giving it up leaves nothing behind. Otherwise it was cut out.
    public let isNew: Bool
    /// Cut out, and nothing visible was left behind.
    public fileprivate(set) var isEverything = false
    /// What is drawn: the clipped and blurred part of `image`.
    private var content: CGImage

    public init(image: CGImage, center: CGPoint, isNew: Bool) {
        self.image = image
        self.center = center
        self.isNew = isNew
        clip = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        size = clip.size
        content = image
        align()
    }

    /// True when nothing was done to it since `other`.
    public func looksLike(_ other: FloatingLayer) -> Bool {
        image === other.image && clip == other.clip && center == other.center && size == other.size
            && angle == other.angle && blur == other.blur
    }

    private var local: CGRect {
        CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
    }

    private func toDocument(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: center.x + point.x * cos(angle) - point.y * sin(angle),
            y: center.y + point.x * sin(angle) + point.y * cos(angle))
    }

    private func toLocal(_ delta: CGSize) -> CGSize {
        CGSize(
            width: delta.width * cos(angle) + delta.height * sin(angle),
            height: -delta.width * sin(angle) + delta.height * cos(angle))
    }

    /// The corners in the document, in the order of drawing.
    public var corners: [CGPoint] {
        [CropHandle.topLeft, .topRight, .bottomRight, .bottomLeft].map { point(of: $0) }
    }

    public func point(of handle: CropHandle) -> CGPoint { toDocument(handle.point(in: local)) }

    /// The upright box around the layer.
    public var bounds: CGRect {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    /// The same in whole pixels. The small inset keeps rounding errors from adding a pixel.
    public var pixelBounds: CGRect { bounds.insetBy(dx: 0.01, dy: 0.01).integral }

    public func contains(_ point: CGPoint) -> Bool {
        let offset = toLocal(CGSize(width: point.x - center.x, height: point.y - center.y))
        return local.contains(CGPoint(x: offset.width, y: offset.height))
    }

    /// Whole pixels while it is not rotated, otherwise its picture would get soft.
    public mutating func align() {
        guard angle == 0 else { return }
        size = CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
        center = CGPoint(
            x: (center.x - size.width / 2).rounded() + size.width / 2,
            y: (center.y - size.height / 2).rounded() + size.height / 2)
    }

    public mutating func resize(_ handle: CropHandle, by delta: CGSize, keepRatio: Bool) {
        let endless = CGRect(x: -1e6, y: -1e6, width: 2e6, height: 2e6)
        let box = CropMath.drag(
            local, handle: handle, by: toLocal(delta), in: endless, ratio: keepRatio ? size.width / size.height : nil)
        center = toDocument(CGPoint(x: box.midX, y: box.midY))
        size = box.size
    }

    /// Moves the border over the picture, which stays where it is. `.move` slides all of it.
    public mutating func clip(_ handle: CropHandle, by delta: CGSize, keepRatio: Bool) {
        let scaleX = size.width / clip.width, scaleY = size.height / clip.height
        let whole = CGRect(
            x: local.minX - clip.minX * scaleX, y: local.minY - clip.minY * scaleY,
            width: CGFloat(image.width) * scaleX, height: CGFloat(image.height) * scaleY)
        let box = CropMath.drag(
            local, handle: handle, by: toLocal(delta), in: whole, ratio: keepRatio ? size.width / size.height : nil)
        let left = ((box.minX - whole.minX) / scaleX).rounded(), top = ((box.minY - whole.minY) / scaleY).rounded()
        let right = ((box.maxX - whole.minX) / scaleX).rounded(), bottom = ((box.maxY - whole.minY) / scaleY).rounded()
        let next = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard next.width >= 1, next.height >= 1 else { return }
        center = toDocument(CGPoint(x: whole.minX + next.midX * scaleX, y: whole.minY + next.midY * scaleY))
        clip = next
        size = CGSize(width: next.width * scaleX, height: next.height * scaleY)
        refresh()
    }

    public mutating func turn(_ turn: ImageTurn) {
        guard let turned = ImageCodec.turned(image, turn) else { return }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        switch turn {
        case .flipHorizontal:
            clip.origin.x = width - clip.maxX
            angle = -angle
        case .flipVertical:
            clip.origin.y = height - clip.maxY
            angle = -angle
        case .clockwise:
            clip = CGRect(x: height - clip.maxY, y: clip.minX, width: clip.height, height: clip.width)
            size = CGSize(width: size.height, height: size.width)
        case .counterclockwise:
            clip = CGRect(x: clip.minY, y: width - clip.maxX, width: clip.height, height: clip.width)
            size = CGSize(width: size.height, height: size.width)
        }
        image = turned
        align()
        refresh()
    }

    public mutating func setBlur(_ radius: CGFloat) {
        guard radius != blur else { return }
        blur = radius
        refresh()
    }

    private mutating func refresh() {
        let part = image.cropping(to: clip) ?? image
        content = blur > 0 ? ImageEffects.blurred(part, radius: blur) ?? part : part
    }

    /// `context` has the coordinates of the document, origin top left.
    public func draw(in context: CGContext) {
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: angle)
        ShapeRenderer.draw(content, in: local, context)
        context.restoreGState()
    }
}

/// Smart guides: pulls a moved box to the edges and the middle of others.
public enum SnapMath {
    public struct Result: Equatable, Sendable {
        public var delta = CGSize.zero
        /// Where the boxes meet, to draw the guides: x of a vertical line, y of a horizontal one.
        public var x: CGFloat?
        public var y: CGFloat?

        public init() {}
    }

    /// Edges meet edges, the middle meets the middle. Each axis takes its nearest match.
    public static func snap(_ box: CGRect, to targets: [CGRect], tolerance: CGFloat) -> Result {
        var result = Result()
        if let (delta, line) = nearest(
            (box.minX, box.midX, box.maxX), targets.map { ($0.minX, $0.midX, $0.maxX) }, tolerance) {
            result.delta.width = delta
            result.x = line
        }
        if let (delta, line) = nearest(
            (box.minY, box.midY, box.maxY), targets.map { ($0.minY, $0.midY, $0.maxY) }, tolerance) {
            result.delta.height = delta
            result.y = line
        }
        return result
    }

    private typealias Lines = (low: CGFloat, middle: CGFloat, high: CGFloat)

    private static func nearest(_ box: Lines, _ targets: [Lines], _ tolerance: CGFloat) -> (CGFloat, CGFloat)? {
        var best: (CGFloat, CGFloat)?
        for target in targets {
            let pairs = [
                (box.low, target.low), (box.low, target.high), (box.high, target.low), (box.high, target.high),
                (box.middle, target.middle),
            ]
            for (from, to) in pairs where abs(to - from) <= min(tolerance, abs(best?.0 ?? .infinity)) {
                if best == nil || abs(to - from) < abs(best!.0) { best = (to - from, to) }
            }
        }
        return best
    }
}
