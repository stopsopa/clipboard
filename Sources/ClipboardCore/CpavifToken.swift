import Foundation

/// An image written as text: `cpavif_` followed by an AVIF file in base64. It lets an image
/// travel through places which take only text (a terminal, a chat, a text file). Pasting an
/// image offers this text next to the image; copying such a text stores the image again.
public enum CpavifToken {
    public static let prefix = "cpavif_"
    /// Limits for decoding, against texts built to exhaust memory.
    public static let maxLength = 5 * 1024 * 1024
    public static let maxSide = 16000

    /// URL-safe alphabet without padding, so most apps select the whole text with a double click.
    public static func string(from avif: Data) -> String {
        prefix + avif.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The text for an image. An image in another format is converted to AVIF at `quality` (0 to 1).
    public static func string(for content: ClipContent, quality: Double) -> String? {
        guard !content.isText else { return nil }
        if content.mime == ImageFormat.avif.mime { return string(from: content.data) }
        guard let image = ImageCodec.decode(content.data),
              let avif = ImageCodec.encode(image, as: .avif, quality: quality) else { return nil }
        return string(from: avif)
    }

    /// Cheap test before reading a long text.
    public static func isCandidate(_ text: String) -> Bool {
        text.drop(while: \.isWhitespace).hasPrefix(prefix)
    }

    /// The image, when the whole text is one valid token. A token inside other text is ignored.
    public static func decode(_ text: String) -> ClipContent? {
        guard text.utf8.count <= maxLength, isCandidate(text) else { return nil }
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst(prefix.count)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: "=", with: "")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        guard let data = Data(base64Encoded: body), let image = TypeDetector.image(from: data),
              max(image.width ?? 0, image.height ?? 0) <= maxSide else { return nil }
        return image
    }
}
