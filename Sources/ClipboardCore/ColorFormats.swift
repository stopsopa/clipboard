import Foundation

/*
 Colours picked from the screen (the colour picker of the popup).

 A colour is stored in the history as its own type: mime `text/x-color`, the text is always
 "#rrggbb" (sRGB, lowercase). That text is the universal form everything else starts from.

 When a colour is pasted, the popup asks in which notation. The list of notations comes from
 `ColorFormats.all` and from nowhere else: the paste menu shows whatever it returns, in that
 order. **To add a notation, add one entry to that function**, nothing else has to change.
 */

/// One colour of the screen: sRGB, 8 bits per channel, no transparency (a pixel has none).
public struct ColorValue: Equatable, Sendable {
    /// The type of a colour item in the `mime` column of the database.
    public static let mime = "text/x-color"

    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads "#rrggbb" (also without "#", in any case, with spaces around).
    public init?(hex: String) {
        var digits = Substring(hex.trimmingCharacters(in: .whitespacesAndNewlines))
        if digits.hasPrefix("#") { digits = digits.dropFirst() }
        guard digits.utf8.count == 6, digits.allSatisfy(\.isHexDigit),
              let value = UInt32(digits, radix: 16) else { return nil }
        self.init(
            red: UInt8((value >> 16) & 0xff), green: UInt8((value >> 8) & 0xff), blue: UInt8(value & 0xff))
    }

    /// The universal form, as stored in the database: "#rrggbb".
    public var hex: String { String(format: "#%02x%02x%02x", red, green, blue) }

    /// How bright the colour looks, 0 (black) ... 1 (white). Decides the colour of a text on it.
    public var luminance: Double {
        let (red, green, blue) = linear
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// Channels 0 ... 1 without the gamma curve of sRGB.
    var linear: (red: Double, green: Double, blue: Double) {
        func channel(_ value: UInt8) -> Double {
            let part = Double(value) / 255
            return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
        }
        return (channel(red), channel(green), channel(blue))
    }
}

/// One notation of a colour: what it is called and the text which is pasted.
public struct ColorFormat: Equatable, Sendable {
    public let name: String
    public let value: String
}

public enum ColorFormats {
    /// Every notation a colour can be pasted in, the first one is the default of the menu.
    /// The only place to change when a notation is added, removed or reordered.
    public static func all(_ color: ColorValue) -> [ColorFormat] {
        let hex = color.hex
        let (hue, saturation, lightness) = hsl(color)
        let (okLightness, chroma, okHue) = oklch(color)
        return [
            ColorFormat(name: "HEX", value: hex),
            ColorFormat(name: "HEX uppercase", value: hex.uppercased()),
            ColorFormat(name: "HEX without #", value: String(hex.dropFirst())),
            ColorFormat(name: "RGB", value: "rgb(\(color.red), \(color.green), \(color.blue))"),
            ColorFormat(name: "HSL", value: "hsl(\(hue), \(saturation)%, \(lightness)%)"),
            ColorFormat(
                name: "OKLCH",
                value: "oklch(\(number(okLightness * 100, digits: 1))% \(number(chroma, digits: 3)) "
                    + "\(number(okHue, digits: 1)))"),
        ]
    }

    /// Hue in degrees, saturation and lightness in percent, all rounded.
    static func hsl(_ color: ColorValue) -> (hue: Int, saturation: Int, lightness: Int) {
        let red = Double(color.red) / 255, green = Double(color.green) / 255, blue = Double(color.blue) / 255
        let high = max(red, green, blue), low = min(red, green, blue), range = high - low
        let lightness = (high + low) / 2
        guard range > 0 else { return (0, 0, Int((lightness * 100).rounded())) }
        let saturation = range / (1 - abs(2 * lightness - 1))
        var hue: Double
        if high == red {
            hue = (green - blue) / range
        } else if high == green {
            hue = (blue - red) / range + 2
        } else {
            hue = (red - green) / range + 4
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        return (Int(hue.rounded()) % 360, Int((saturation * 100).rounded()), Int((lightness * 100).rounded()))
    }

    /// OKLCH of CSS: lightness 0 ... 1, chroma, hue in degrees (0 for greys, which have none).
    static func oklch(_ color: ColorValue) -> (lightness: Double, chroma: Double, hue: Double) {
        let (red, green, blue) = color.linear
        let long = cbrt(0.4122214708 * red + 0.5363325363 * green + 0.0514459929 * blue)
        let medium = cbrt(0.2119034982 * red + 0.6806995451 * green + 0.1073969566 * blue)
        let short = cbrt(0.0883024619 * red + 0.2817188376 * green + 0.6299787005 * blue)
        let lightness = 0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short
        let greenRed = 1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short
        let blueYellow = 0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short
        let chroma = hypot(greenRed, blueYellow)
        guard chroma >= 0.0005 else { return (lightness, 0, 0) }
        let hue = atan2(blueYellow, greenRed) * 180 / .pi
        return (lightness, chroma, hue < 0 ? hue + 360 : hue)
    }

    /// A number with at most `digits` decimals and no zeros at the end: 62.8, 0.26, 30.
    private static func number(_ value: Double, digits: Int) -> String {
        var text = String(format: "%.\(digits)f", value)
        if text.contains(".") {
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        return text == "-0" ? "0" : text
    }
}
