import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import libwebp

/// Formats the image editor can save. macOS can only read WebP, so that one is written by
/// libwebp, which is compiled into the app.
public enum ImageFormat: String, CaseIterable, Codable, Sendable {
    case avif, jpeg, png, webp

    public var mime: String { "image/\(rawValue)" }
    public var label: String { rawValue.uppercased() }
    public var hasQuality: Bool { self != .png }
    public var hasTransparency: Bool { self != .jpeg }

    var typeIdentifier: String {
        switch self {
        case .avif: "public.avif"
        case .jpeg: "public.jpeg"
        case .png: "public.png"
        case .webp: "org.webmproject.webp"
        }
    }
}

/// Changes of orientation which lose nothing.
public enum ImageTurn: Sendable {
    case flipHorizontal, flipVertical, clockwise, counterclockwise
}

/// Decoding, scaling and encoding of images, shared by the editor and the `cpavif_` text.
public enum ImageCodec {
    /// ImageIO refuses AVIF at quality 1.0 (there is no lossless AVIF) and gets poor below 0.05.
    public static let qualityRange = 0.05...0.99

    /// Decodes with the EXIF rotation applied, so width and height are what the user sees.
    public static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard (info?[kCGImagePropertyOrientation] as? Int ?? 1) != 1,
              let width = info?[kCGImagePropertyPixelWidth] as? Int,
              let height = info?[kCGImagePropertyPixelHeight] as? Int
        else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ] as CFDictionary)
    }

    /// A bitmap to draw into: sRGB with transparency, origin in the bottom left corner.
    public static func context(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    public static func scaled(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        if width == image.width && height == image.height { return image }
        guard let context = context(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    public static func turned(_ image: CGImage, _ turn: ImageTurn) -> CGImage? {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let swaps = turn == .clockwise || turn == .counterclockwise
        guard let context = context(
            width: swaps ? image.height : image.width, height: swaps ? image.width : image.height) else { return nil }
        // Written as matrices: a rotation by an angle has rounding errors, which soften the pixels.
        let matrix = switch turn {
        case .flipHorizontal: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: width, ty: 0)
        case .flipVertical: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: height)
        case .clockwise: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        case .counterclockwise: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        }
        context.concatenate(matrix)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// `quality` from 0 to 1, ignored for PNG. JPEG has no transparency: it becomes white.
    public static func encode(_ image: CGImage, as format: ImageFormat, quality: Double) -> Data? {
        var image = image
        var options: [CFString: Any] = [:]
        switch format {
        case .avif:
            options[kCGImageDestinationLossyCompressionQuality] =
                min(max(quality, qualityRange.lowerBound), qualityRange.upperBound)
        case .jpeg:
            options[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0), 1)
            guard let flat = onWhite(image) else { return nil }
            image = flat
        case .png:
            break
        case .webp:
            return encodeWebP(image, quality: quality)
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, format.typeIdentifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// Lossy WebP with transparency. libwebp wants the colours not multiplied by the alpha,
    /// which a CGContext cannot hold, so they are divided back after drawing.
    private static func encodeWebP(_ image: CGImage, quality: Double) -> Data? {
        guard let context = context(width: image.width, height: image.height), let pixels = context.data
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var buffer = vImage_Buffer(
            data: pixels, height: vImagePixelCount(image.height), width: vImagePixelCount(image.width),
            rowBytes: context.bytesPerRow)
        guard vImageUnpremultiplyData_RGBA8888(&buffer, &buffer, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        else { return nil }
        var output: UnsafeMutablePointer<UInt8>?
        let size = WebPEncodeRGBA(
            pixels.assumingMemoryBound(to: UInt8.self), Int32(image.width), Int32(image.height),
            Int32(context.bytesPerRow), Float(min(max(quality, 0), 1) * 100), &output)
        guard let output else { return nil }
        defer { WebPFree(output) }
        return size > 0 ? Data(bytes: output, count: size) : nil
    }

    private static func onWhite(_ image: CGImage) -> CGImage? {
        guard let context = context(width: image.width, height: image.height) else { return nil }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(frame)
        context.draw(image, in: frame)
        return context.makeImage()
    }
}
