import CoreImage
import CoreImage.CIFilterBuiltins

/*
 Effects of the image editor which need the pixels under them: pixelate and blur (to hide
 things) and the spotlight (to dim and blur everything around an area).

 They stay objects like the other shapes, so what they show has to be computed again whenever
 something under them changes. `EffectCache` keeps the result as long as nothing did.
 */
public enum ImageEffects {
    private static let context = CIContext()
    private static let colors = CGColorSpace(name: CGColorSpace.sRGB)!

    public static func blurred(_ image: CGImage, radius: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        return bitmap(input.clampedToExtent().applyingGaussianBlur(sigma: radius), input.extent)
    }

    private static func bitmap(_ image: CIImage, _ area: CGRect) -> CGImage? {
        context.createCGImage(image.cropped(to: area), from: area, format: .RGBA8, colorSpace: colors)
    }

    /// Every block gets its average colour. Blocks are counted from `origin` (the place of the
    /// image in the document), so they stand still while the area is moved or drawn larger.
    static func pixelated(_ image: CGImage, block: Int, origin: CGPoint) -> CGImage? {
        let width = image.width, height = image.height, block = max(2, block)
        guard let context = ImageCodec.context(width: width, height: height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self), row = context.bytesPerRow
        // Starts of the blocks along one side; the first one may be cut.
        func starts(_ length: Int, _ offset: Int) -> [Int] {
            let first = ((-offset % block) + block) % block
            return (first == 0 ? [] : [0]) + Array(stride(from: first, to: length, by: block)) + [length]
        }
        let columns = starts(width, Int(origin.x)), rows = starts(height, Int(origin.y))
        for (top, bottom) in zip(rows, rows.dropFirst()) where bottom > top {
            for (left, right) in zip(columns, columns.dropFirst()) where right > left {
                var red = 0, green = 0, blue = 0, alpha = 0
                for y in top..<bottom {
                    var pixel = bytes + y * row + left * 4
                    for _ in left..<right {
                        red += Int(pixel[0]); green += Int(pixel[1]); blue += Int(pixel[2]); alpha += Int(pixel[3])
                        pixel += 4
                    }
                }
                let count = (bottom - top) * (right - left)
                let average = (UInt8(red / count), UInt8(green / count), UInt8(blue / count), UInt8(alpha / count))
                for y in top..<bottom {
                    var pixel = bytes + y * row + left * 4
                    for _ in left..<right {
                        (pixel[0], pixel[1], pixel[2], pixel[3]) = average
                        pixel += 4
                    }
                }
            }
        }
        return context.makeImage()
    }

    /// `image` (the whole `canvas`) dimmed and blurred around the area of the spotlight. Inside
    /// of it the result means nothing, the caller draws only what is outside.
    static func spotlight(_ image: CGImage, _ shape: Annotation, ellipse: Bool, canvas: CGRect) -> CGImage? {
        // A draft is smaller than the canvas, and so is its blur.
        let radius = shape.amount * CGFloat(image.width) / canvas.width
        let mask = shape.gradient > 0 ? spotlightMask(shape, ellipse: ellipse, canvas: canvas) : nil
        var result = image
        if shape.amount > 0 {
            if let mask {
                let input = CIImage(cgImage: image)
                let scale = CGAffineTransform(
                    scaleX: input.extent.width / CGFloat(mask.width), y: input.extent.height / CGFloat(mask.height))
                let filter = CIFilter.maskedVariableBlur()
                filter.inputImage = input.clampedToExtent()
                // Without a colour space the values of the mask are taken as they are.
                filter.mask = CIImage(cgImage: mask, options: [.colorSpace: NSNull()])
                    .clampedToExtent().transformed(by: scale)
                filter.radius = Float(radius)
                result = filter.outputImage.flatMap { bitmap($0, input.extent) } ?? image
            } else {
                result = blurred(image, radius: radius) ?? image
            }
        }
        guard let context = ImageCodec.context(width: image.width, height: image.height) else { return nil }
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(result, in: full)
        if let mask { context.clip(to: full, mask: mask) }
        context.setFillColor(CGColor(gray: 0, alpha: shape.dim))
        context.fill(full)
        return context.makeImage()
    }

    /// How strong the effect is: 0 at the border of the area, 1 in the farthest corner of the
    /// canvas (or earlier, with a smaller `gradient`). Small, it is only ever a soft gradient.
    ///
    /// It grows with the real distance, the same in all directions. Measured towards each edge of
    /// the canvas instead, the light gets lopsided and has creases towards the corners.
    static func spotlightMask(_ shape: Annotation, ellipse: Bool, canvas: CGRect) -> CGImage? {
        let scale = min(1, 512 / max(canvas.width, canvas.height))
        let width = max(1, Int(canvas.width * scale)), height = max(1, Int(canvas.height * scale))
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let data = context.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let box = shape.frame, halfWidth = max(1, box.width / 2), halfHeight = max(1, box.height / 2)
        /// Pixels between a place (from the middle of the area) and the border, 0 inside.
        func distance(_ dx: CGFloat, _ dy: CGFloat) -> CGFloat {
            if ellipse {
                // Along the ray from the middle, which is smooth everywhere.
                let radius = hypot(dx / halfWidth, dy / halfHeight)
                return radius > 1 ? hypot(dx, dy) * (1 - 1 / radius) : 0
            }
            return hypot(max(0, abs(dx) - halfWidth), max(0, abs(dy) - halfHeight))
        }
        let farthest = [canvas.minX, canvas.maxX].flatMap { x in
            [canvas.minY, canvas.maxY].map { y in distance(x - box.midX, y - box.midY) }
        }.max() ?? 0
        let length = max(1, farthest * shape.gradient)
        for row in 0..<height {
            let dy = canvas.minY + (CGFloat(row) + 0.5) / CGFloat(height) * canvas.height - box.midY
            for column in 0..<width {
                let dx = canvas.minX + (CGFloat(column) + 0.5) / CGFloat(width) * canvas.width - box.midX
                let part = min(1, distance(dx, dy) / length)
                // Starts and ends gently, a straight ramp shows as an edge at both ends.
                let strength = part * part * (3 - 2 * part)
                bytes[row * context.bytesPerRow + column] = UInt8(strength * 255)
            }
        }
        return context.makeImage()
    }
}

/// Results of the effects of one document. Not safe to share between threads.
public final class EffectCache {
    private struct Entry {
        let document: ImageDocument
        let shape: Annotation
        let area: CGRect
        let image: CGImage
        let draft: Bool
    }

    /// Computes the spotlight, which covers the whole image, in a lower resolution. For the
    /// time something is dragged: in full it takes too long to follow the mouse.
    public var draft = false

    private var entries: [UUID: Entry] = [:]

    public init() {}

    /// The pixels which the effect at `index` shows, and where they belong.
    func patch(at index: Int, of document: ImageDocument) -> (image: CGImage, area: CGRect)? {
        let shape = document.shapes[index]
        let area = shape.reach(in: document.canvas).integral.intersection(document.canvas)
        guard !area.isEmpty else { return nil }
        var below = document
        below.shapes = Array(document.shapes[..<index])
        var scale: CGFloat = 1
        if draft, case .spotlight = shape.kind { scale = min(1, 900 / max(area.width, area.height)) }
        if let entry = entries[shape.id], !entry.draft || scale < 1, entry.shape == shape, entry.document.image === below.image,
           entry.document.frame == below.frame, entry.document.canvas == below.canvas,
           entry.document.shapes == below.shapes {
            return (entry.image, entry.area)
        }
        guard let source = below.render(area, scale: scale, cache: self) else { return nil }
        let result: CGImage? = switch shape.kind {
        case .redact(.pixelate, _): ImageEffects.pixelated(source, block: Int(shape.amount), origin: area.origin)
        case .redact(.blur, _): ImageEffects.blurred(source, radius: shape.amount)
        case .spotlight(let ellipse):
            ImageEffects.spotlight(source, shape, ellipse: ellipse, canvas: document.canvas)
        default: nil
        }
        guard let result else { return nil }
        entries[shape.id] = Entry(document: below, shape: shape, area: area, image: result, draft: scale < 1)
        return (result, area)
    }

    /// Forgets shapes which are gone. Called by the editor after drawing.
    public func prune(keeping shapes: [Annotation]) {
        guard !entries.isEmpty else { return }
        let ids = Set(shapes.map(\.id))
        entries = entries.filter { ids.contains($0.key) }
    }
}
