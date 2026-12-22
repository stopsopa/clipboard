import Foundation

/// An image written as text: `cpavif_` followed by an AVIF file in base62 (digits and letters
/// only). It lets an image travel through places which take only text (a terminal, a chat, a
/// text file). Pasting an image offers this text next to the image; copying such a text
/// stores the image again.
///
/// Why base62 and not base64: every character of base64 beyond letters and digits (`+ / -`)
/// ends a "word" in some app, so a double click selected only a piece of the text. Base62
/// costs 3 % more characters. Texts in the first format (URL-safe base64) are still read.
public enum CpavifToken {
    public static let prefix = "cpavif_"
    /// Limits for decoding, against texts built to exhaust memory.
    public static let maxLength = 5 * 1024 * 1024
    public static let maxSide = 16000

    public static func string(from avif: Data) -> String { prefix + base62(avif) }

    /// Quality of the conversion of an image which is not AVIF yet. Not a setting: who wants
    /// another quality or size saves a version in the image editor and pastes that one.
    public static let conversionQuality = 0.6

    /// The AVIF file a text stands for. An AVIF image is taken as it is, byte for byte; an
    /// image in another format is converted at `quality` (0 to 1).
    public static func avif(for content: ClipContent, quality: Double = conversionQuality) -> Data? {
        guard !content.isText else { return nil }
        if content.mime == ImageFormat.avif.mime { return content.data }
        guard let image = ImageCodec.decode(content.data) else { return nil }
        return ImageCodec.encode(image, as: .avif, quality: quality)
    }

    /// The text for an image, see `avif(for:quality:)`.
    public static func string(for content: ClipContent, quality: Double = conversionQuality) -> String? {
        avif(for: content, quality: quality).map(string(from:))
    }

    /// Cheap test before reading a long text.
    public static func isCandidate(_ text: String) -> Bool {
        text.drop(while: \.isWhitespace).hasPrefix(prefix)
    }

    /// The image, when the whole text is one valid token. Spaces and line breaks are ignored,
    /// because terminals and chats wrap long lines. A token followed or preceded by other
    /// text is not an image: the bytes must be exactly one AVIF file.
    public static func decode(_ text: String) -> ClipContent? {
        guard text.utf8.count <= maxLength, isCandidate(text) else { return nil }
        let body = Array(text.utf8.filter { !isSpace($0) }.dropFirst(prefix.utf8.count))
        guard !body.isEmpty else { return nil }
        for data in [data(base62: body), data(base64: body)] {
            if let data, isWholeAvif(data), let image = TypeDetector.image(from: data),
               image.mime == ImageFormat.avif.mime,
               max(image.width ?? 0, image.height ?? 0) <= maxSide {
                return image
            }
        }
        return nil
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (0x09...0x0d).contains(byte) }

    // MARK: base62
    // Blocks of 8 bytes become 11 characters. A shorter last block becomes as many
    // characters as its bytes need, which also tells the decoder how many bytes it had.

    private static let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)
    /// Characters used for a block of 0 to 8 bytes.
    private static let blockLengths = [0, 2, 3, 5, 6, 7, 9, 10, 11]

    static func base62(_ data: Data) -> String {
        let bytes = [UInt8](data)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count * 11 / 8 + 11)
        for start in stride(from: 0, to: bytes.count, by: 8) {
            let block = bytes[start..<min(start + 8, bytes.count)]
            var value = block.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            var characters = [UInt8](repeating: alphabet[0], count: blockLengths[block.count])
            for position in characters.indices.reversed() {
                characters[position] = alphabet[Int(value % 62)]
                value /= 62
            }
            output += characters
        }
        return String(decoding: output, as: UTF8.self)
    }

    static func data(base62 text: [UInt8]) -> Data? {
        var output = Data(capacity: text.count * 8 / 11 + 8)
        for start in stride(from: 0, to: text.count, by: 11) {
            let block = text[start..<min(start + 11, text.count)]
            guard let size = blockLengths.firstIndex(of: block.count), size > 0 else { return nil }
            var value: UInt64 = 0
            for character in block {
                guard let digit = digit(character) else { return nil }
                let (product, overflow) = value.multipliedReportingOverflow(by: 62)
                let (sum, carry) = product.addingReportingOverflow(digit)
                guard !overflow, !carry else { return nil }
                value = sum
            }
            // More than the bytes of this block can hold: not written by `base62`.
            if size < 8 && value >> (UInt64(size) * 8) != 0 { return nil }
            for shift in stride(from: (size - 1) * 8, through: 0, by: -8) {
                output.append(UInt8(truncatingIfNeeded: value >> UInt64(shift)))
            }
        }
        return output
    }

    private static func digit(_ character: UInt8) -> UInt64? {
        switch character {
        case 0x30...0x39: UInt64(character - 0x30)
        case 0x41...0x5a: UInt64(character - 0x41 + 10)
        case 0x61...0x7a: UInt64(character - 0x61 + 36)
        default: nil
        }
    }

    /// The first format of the token, standard or URL-safe base64.
    private static func data(base64 text: [UInt8]) -> Data? {
        var body = String(decoding: text, as: UTF8.self)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: "=", with: "")
        body += String(repeating: "=", count: (4 - body.count % 4) % 4)
        return Data(base64Encoded: body)
    }

    /// An AVIF file is a row of boxes, each starting with its length. They must end exactly
    /// where the data ends; image decoders alone would accept a file with a tail of garbage.
    private static func isWholeAvif(_ data: Data) -> Bool {
        let bytes = [UInt8](data)
        func number(at offset: Int, bytes count: Int) -> UInt64 {
            bytes[offset..<offset + count].reduce(0) { $0 << 8 | UInt64($1) }
        }
        var offset = 0
        while offset < bytes.count {
            guard offset + 8 <= bytes.count else { return false }
            var size = number(at: offset, bytes: 4)
            if size == 0 { return true }
            if size == 1 {
                guard offset + 16 <= bytes.count else { return false }
                size = number(at: offset + 8, bytes: 8)
                if size < 16 { return false }
            } else if size < 8 {
                return false
            }
            guard size <= UInt64(bytes.count - offset) else { return false }
            offset += Int(size)
        }
        return !bytes.isEmpty
    }
}
