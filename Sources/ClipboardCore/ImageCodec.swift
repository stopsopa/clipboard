import CoreGraphics
import Foundation
import ImageIO

/// Formats the image editor can save. WebP is missing because macOS can only read it.
public enum ImageFormat: String, CaseIterable, Codable, Sendable {
    case avif, jpeg, png

    public var mime: String { "image/\(rawValue)" }
    public var label: String { rawValue.uppercased() }
    public var hasQuality: Bool { self != .png }
    public var hasTransparency: Bool { self != .jpeg }

    var typeIdentifier: String {
        switch self {
        case .avif: "public.avif"
        case .jpeg: "public.jpeg"
        case .png: "public.png"
        }
    }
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
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, format.typeIdentifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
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
