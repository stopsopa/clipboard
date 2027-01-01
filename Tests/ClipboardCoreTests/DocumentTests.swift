import AppKit
import Testing
@testable import ClipboardCore

/// An image of one colour.
private func plain(_ width: Int, _ height: Int, _ color: RGBA) -> CGImage {
    let context = ImageCodec.context(width: width, height: height)!
    context.setFillColor(color.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

private let red = RGBA(red: 1, green: 0, blue: 0)
private let blue = RGBA(red: 0, green: 0, blue: 1)
private let white = RGBA(red: 1, green: 1, blue: 1)

/// Black and white columns, each one pixel wide: any average of them is grey.
private func stripes(_ width: Int = 64, _ height: Int = 64) -> CGImage {
    let context = ImageCodec.context(width: width, height: height)!
    context.setFillColor(white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(gray: 0, alpha: 1))
    for x in stride(from: 0, to: width, by: 2) { context.fill(CGRect(x: x, y: 0, width: 1, height: height)) }
    return context.makeImage()!
}

@Suite struct DocumentTests {
    @Test func joinsAnImageOnTheLeft() throws {
        var document = ImageDocument(image: plain(40, 30, red))
        let shape = Annotation(kind: .rectangle, start: CGPoint(x: 30, y: 5), end: CGPoint(x: 36, y: 10))
        document.shapes = [shape]
        document.embed(FloatingLayer(image: plain(20, 50, blue), center: CGPoint(x: -10, y: 15), isNew: true))
        #expect(document.canvas == CGRect(x: -20, y: -10, width: 60, height: 50))
        // Not touched by the layer: still an object, in the same place.
        #expect(document.shapes == [shape])
        let image = try #require(document.flatten())
        #expect(image.width == 60 && image.height == 50)
        #expect(pixel(image, 5, 5) == [0, 0, 255, 255])
        #expect(pixel(image, 25, 15) == [255, 0, 0, 255])
        #expect(pixel(image, 50, 2)[3] == 0)
    }

    @Test func layerCoversTheShapesUnderIt() throws {
        var document = ImageDocument(image: plain(40, 40, white))
        document.shapes = [
            Annotation(kind: .line, start: CGPoint(x: 0, y: 20), end: CGPoint(x: 40, y: 20), color: red)]
        document.embed(FloatingLayer(image: plain(10, 10, blue), center: CGPoint(x: 20, y: 20), isNew: true))
        let image = try #require(document.flatten())
        #expect(document.shapes.isEmpty)
        #expect(pixel(image, 20, 20) == [0, 0, 255, 255])
        #expect(pixel(image, 5, 20) == [255, 0, 0, 255])
    }

    @Test func hiddenPixelsStayHiddenWhenTheCanvasGrows() throws {
        var document = ImageDocument(image: plain(40, 40, red), canvas: CGRect(x: 10, y: 10, width: 20, height: 20))
        document.expand(toInclude: CGRect(x: 0, y: 15, width: 5, height: 5))
        #expect(document.canvas == CGRect(x: 0, y: 10, width: 30, height: 20))
        let image = try #require(document.flatten())
        #expect(pixel(image, 5, 5)[3] == 0)
        #expect(pixel(image, 15, 5) == [255, 0, 0, 255])
    }

    @Test func liftLeavesAHoleAndACopyDoesNot() throws {
        let area = CGRect(x: 10, y: 10, width: 10, height: 10)
        for copy in [false, true] {
            var document = ImageDocument(image: plain(40, 40, red))
            let lifted = document.lift(area, copy: copy)
            var layer = try #require(lifted)
            layer.center.x += 30
            document.embed(layer)
            let image = try #require(document.flatten())
            #expect(image.width == 50)
            #expect(pixel(image, 15, 15)[3] == (copy ? 255 : 0))
            #expect(pixel(image, 45, 15) == [255, 0, 0, 255])
        }
    }

    @Test func eraserMakesTransparentAlsoShapes() throws {
        var document = ImageDocument(image: plain(40, 40, white))
        document.shapes = [
            Annotation(kind: .line, start: CGPoint(x: 0, y: 20), end: CGPoint(x: 40, y: 20), color: red)]
        var eraser = Annotation(kind: .eraser, start: .zero, end: .zero, lineWidth: 10)
        eraser.points = [CGPoint(x: 20, y: 0), CGPoint(x: 20, y: 40)]
        document.shapes.append(eraser)
        document.rasterize([eraser.id])
        #expect(document.shapes.isEmpty)
        let image = try #require(document.flatten())
        #expect(pixel(image, 20, 20)[3] == 0)
        #expect(pixel(image, 5, 20) == [255, 0, 0, 255])
    }

    @Test func rasterizeKeepsTheOrder() {
        func box(_ x: CGFloat) -> Annotation {
            Annotation(kind: .rectangle, start: CGPoint(x: x, y: 5), end: CGPoint(x: x + 10, y: 15))
        }
        let below = box(5), far = box(60), chosen = box(10), above = box(12)
        var document = ImageDocument(image: plain(100, 20, white), shapes: [below, far, chosen, above])
        document.rasterize([chosen.id])
        #expect(document.shapes == [far, above])
    }

    @Test func turnsFourTimesToTheSame() throws {
        var document = ImageDocument(image: testImage(80, 60), canvas: CGRect(x: 10, y: 0, width: 50, height: 60))
        document.shapes = [Annotation(kind: .arrow, start: CGPoint(x: 12, y: 50), end: CGPoint(x: 40, y: 8))]
        let before = document
        document.turn(.clockwise)
        #expect(document.canvas.size == CGSize(width: 60, height: 50))
        // The transparent corner goes from the top left to the top right.
        let image = try #require(document.flatten())
        #expect(pixel(image, 2, 2)[3] == 255 && pixel(image, 57, 2)[3] == 0)
        document.turn(.counterclockwise)
        #expect(document.canvas == before.canvas && document.frame == before.frame && document.shapes == before.shapes)
        for turn in [ImageTurn.flipHorizontal, .flipVertical, .clockwise, .clockwise] { document.turn(turn) }
        #expect(document.canvas == before.canvas && document.frame == before.frame && document.shapes == before.shapes)
        #expect(pixel(try #require(document.flatten()), 2, 2)[3] == 0)
    }
}

@Suite struct StampTests {
    @Test func exclamationMarkHasItsDot() throws {
        var stamp = Annotation(kind: .stamp(.exclamation), start: CGPoint(x: 50, y: 50), end: .zero)
        stamp.fontSize = 60
        let image = try #require(ImageDocument(image: plain(100, 100, blue), shapes: [stamp]).flatten())
        // The circle is 90 pixels wide: the line, the gap and the dot.
        #expect(pixel(image, 50, 40) == [255, 255, 255, 255])
        #expect(pixel(image, 50, 63)[2] < 100)
        #expect(pixel(image, 50, 72) == [255, 255, 255, 255])
    }
}

@Suite struct TextBoxTests {
    private func text(_ width: CGFloat) -> Annotation {
        var text = Annotation(
            kind: .text("several words which need more than one line"), start: CGPoint(x: 10, y: 10), end: .zero,
            fontSize: 20)
        text.box.width = width
        return text
    }

    @Test func narrowBoxWraps() throws {
        let free = text(0).bounds, wrapped = text(120).bounds
        #expect(wrapped.width == 120 && wrapped.height > free.height * 2.5)
        // Nothing is drawn beside the box, and something in its last line.
        let image = try #require(ImageDocument(image: plain(500, 300, white), shapes: [text(120)]).flatten())
        func drawn(_ columns: Range<Int>, _ rows: Range<Int>) -> Bool {
            rows.contains { y in columns.contains { pixel(image, $0, y)[1] < 200 } }
        }
        #expect(!drawn(132..<300, 10..<60))
        #expect(drawn(10..<130, Int(wrapped.maxY) - 20..<Int(wrapped.maxY)))
    }

    @Test func handlesKeepTheOppositeSide() {
        let before = text(200)
        var changed = before
        changed.resizeText(.left, from: before, by: CGSize(width: 80, height: 50))
        #expect(changed.bounds.minX == 90 && changed.bounds.maxX == 210 && changed.bounds.minY == 10)
        #expect(changed.bounds.height > before.bounds.height)
        // Pushed down further than the text is high: the bottom stays.
        changed = before
        changed.resizeText(.top, from: before, by: CGSize(width: 0, height: 500))
        #expect(changed.bounds == before.bounds)
        changed.resizeText(.bottom, from: before, by: CGSize(width: 0, height: 40))
        #expect(changed.bounds.height == before.bounds.height + 40)
    }
}

@Suite struct EffectTests {
    private func redacted(_ redaction: Annotation.Redaction, brush: Bool) throws -> CGImage {
        var shape = Annotation(
            kind: .redact(redaction, brush: brush), start: CGPoint(x: 16, y: 16), end: CGPoint(x: 48, y: 48), lineWidth: 20)
        shape.amount = 8
        if brush { shape.points = [CGPoint(x: 20, y: 32), CGPoint(x: 44, y: 32)] }
        return try #require(ImageDocument(image: stripes(), shapes: [shape]).flatten())
    }

    @Test func redactionRemovesDetails() throws {
        for redaction in [Annotation.Redaction.pixelate, .blur] {
            for brush in [false, true] {
                let image = try redacted(redaction, brush: brush)
                let a = pixel(image, 32, 32), b = pixel(image, 33, 32)
                #expect(abs(a[0] - b[0]) < 12 && a[0] > 60 && a[0] < 230 && a[3] == 255, "\(redaction) \(brush)")
                // Outside everything is as it was.
                #expect(pixel(image, 4, 32)[0] == 0 && pixel(image, 5, 32)[0] == 255)
            }
        }
    }

    @Test func rotatedRedactionHidesOnlyItsBox() throws {
        var shape = Annotation(
            kind: .redact(.pixelate, brush: false), start: CGPoint(x: 12, y: 28), end: CGPoint(x: 52, y: 36))
        shape.amount = 8
        shape.angle = .pi / 2
        let image = try #require(ImageDocument(image: stripes(), shapes: [shape]).flatten())
        func hidden(_ x: Int, _ y: Int) -> Bool { abs(pixel(image, x, y)[0] - pixel(image, x + 1, y)[0]) < 12 }
        // It stands upright now.
        #expect(hidden(31, 16) && hidden(31, 48) && !hidden(16, 32) && !hidden(46, 32))
        #expect(shape.contains(CGPoint(x: 32, y: 14), tolerance: 0) && !shape.contains(CGPoint(x: 14, y: 32), tolerance: 0))

        var longer = shape
        longer.resize(.right, from: shape, by: CGSize(width: 0, height: 10), keepRatio: false)
        #expect(abs(longer.bounds.maxY - 62) < 0.001 && abs(longer.bounds.minY - shape.bounds.minY) < 0.001)
    }

    @Test func spotlightDimsOutsideWithAGradient() throws {
        var shape = Annotation(
            kind: .spotlight(ellipse: false), start: CGPoint(x: 40, y: 40), end: CGPoint(x: 60, y: 60))
        shape.dim = 0.5
        func row(_ shape: Annotation) throws -> [Int] {
            let image = try #require(ImageDocument(image: plain(100, 100, white), shapes: [shape]).flatten())
            return [50, 64, 80, 98].map { pixel(image, $0, 50)[0] }
        }
        let sharp = try row(shape)
        #expect(sharp[0] == 255 && sharp[1...].allSatisfy { abs($0 - 128) < 4 })
        for amount in [CGFloat(0), 5] {
            shape.gradient = 1
            shape.amount = amount
            let soft = try row(shape)
            #expect(soft[0] == 255 && soft[1] > 230 && soft[1] > soft[2] && soft[2] > soft[3] && soft[3] < 175)
        }
    }

    /// The area is near the right edge, the light must not be squeezed there.
    @Test func spotlightFadesTheSameInAllDirections() throws {
        for ellipse in [false, true] {
            var shape = Annotation(
                kind: .spotlight(ellipse: ellipse), start: CGPoint(x: 140, y: 80), end: CGPoint(x: 160, y: 100))
            shape.dim = 1
            shape.gradient = 0.5
            let image = try #require(ImageDocument(image: plain(200, 200, white), shapes: [shape]).flatten())
            let around = [(105, 90), (194, 90), (149, 45), (149, 134)].map { pixel(image, $0.0, $0.1)[0] }
            #expect(around.max()! - around.min()! < 12 && around[0] < 200, "\(around)")
            #expect(pixel(image, 1, 198)[0] < 5)
        }
    }

    @Test func cacheFollowsWhatIsUnderTheEffect() throws {
        let cache = EffectCache()
        var hide = Annotation(
            kind: .redact(.pixelate, brush: false), start: CGPoint(x: 0, y: 0), end: CGPoint(x: 20, y: 20))
        hide.amount = 10
        var document = ImageDocument(image: plain(40, 40, white), shapes: [hide])
        #expect(pixel(try #require(document.render(document.canvas, cache: cache)), 10, 10) == [255, 255, 255, 255])
        var dot = Annotation(kind: .line, start: CGPoint(x: 0, y: 10), end: CGPoint(x: 20, y: 10), color: red, lineWidth: 30)
        document.shapes.insert(dot, at: 0)
        #expect(pixel(try #require(document.render(document.canvas, cache: cache)), 10, 10)[1] < 60)
        dot.color = blue
        document.shapes[0] = dot
        #expect(pixel(try #require(document.render(document.canvas, cache: cache)), 10, 10)[0] < 60)
    }
}

@Suite struct LayerTests {
    private let layer = FloatingLayer(image: plain(100, 50, red), center: CGPoint(x: 50, y: 25), isNew: true)

    @Test func resizeKeepsTheOppositeCorner() {
        var free = layer
        free.resize(.bottomRight, by: CGSize(width: 20, height: 50), keepRatio: false)
        #expect(free.bounds == CGRect(x: 0, y: 0, width: 120, height: 100))
        var ratio = layer
        ratio.resize(.topLeft, by: CGSize(width: -100, height: 0), keepRatio: true)
        #expect(ratio.bounds == CGRect(x: -100, y: -50, width: 200, height: 100))
    }

    @Test func clipLeavesThePictureInPlace() {
        var clipped = layer
        clipped.resize(.bottomRight, by: CGSize(width: 100, height: 50), keepRatio: false)
        clipped.clip(.left, by: CGSize(width: 40, height: 0), keepRatio: false)
        #expect(clipped.clip == CGRect(x: 20, y: 0, width: 80, height: 50))
        #expect(clipped.bounds == CGRect(x: 40, y: 0, width: 160, height: 100))
        // Dragged back further than the picture goes: all of it is there again.
        clipped.clip(.left, by: CGSize(width: -500, height: 0), keepRatio: false)
        #expect(clipped.bounds == CGRect(x: 0, y: 0, width: 200, height: 100))
    }

    @Test func handlesWorkOnARotatedLayer() {
        var rotated = layer
        rotated.angle = .pi / 2
        let fixed = rotated.point(of: .left)
        // Its right side looks down now.
        rotated.resize(.right, by: CGSize(width: 0, height: 30), keepRatio: false)
        #expect(abs(rotated.size.width - 130) < 0.001 && abs(rotated.size.height - 50) < 0.001)
        #expect(hypot(rotated.point(of: .left).x - fixed.x, rotated.point(of: .left).y - fixed.y) < 0.001)
        #expect(rotated.pixelBounds.width == 50)
    }

    @Test func turnSwapsTheSides() {
        var turned = layer
        turned.clip(.left, by: CGSize(width: 40, height: 0), keepRatio: false)
        turned.turn(.clockwise)
        #expect(turned.size == CGSize(width: 50, height: 60))
        #expect(turned.clip == CGRect(x: 0, y: 40, width: 50, height: 60))
    }
}

@Suite struct SnapTests {
    private let canvas = CGRect(x: 0, y: 0, width: 100, height: 100)

    @Test func edgesAndMiddle() {
        let side = SnapMath.snap(CGRect(x: 103, y: 30, width: 20, height: 20), to: [canvas], tolerance: 5)
        #expect(side.delta == CGSize(width: -3, height: 0) && side.x == 100 && side.y == nil)
        let middle = SnapMath.snap(CGRect(x: 42, y: 41, width: 20, height: 20), to: [canvas], tolerance: 5)
        #expect(middle.delta == CGSize(width: -2, height: -1) && middle.x == 50 && middle.y == 50)
    }

    @Test func takesTheNearest() {
        let other = CGRect(x: 104, y: 300, width: 5, height: 5)
        let result = SnapMath.snap(CGRect(x: 103, y: 30, width: 20, height: 20), to: [canvas, other], tolerance: 5)
        #expect(result.x == 104 && result.delta.width == 1)
    }
}
