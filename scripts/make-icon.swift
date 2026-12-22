// Draws Resources/AppIcon.icns (Finder, Settings, permission lists) from the SVG which is
// also the icon in the menu bar. The result is committed, so run it only after changing the
// SVG or the look of the icon.
//
// Usage, from the root of the project:
//   swift scripts/make-icon.swift

import AppKit

let svgPath = "Resources/icons/andrsrxn-copy-image.svg"
let output = "Resources/AppIcon.icns"

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("scripts/make-icon.swift error: \(message)\n".utf8))
    exit(1)
}

guard let svg = try? String(contentsOfFile: svgPath, encoding: .utf8),
      let glyph = NSImage(data: Data(svg.replacingOccurrences(of: "currentColor", with: "#ffffff").utf8))
else { fail("cannot read \(svgPath), run it from the root of the project") }

/// Sizes follow the macOS icon grid: on a 1024 canvas the tile is 824 wide.
func png(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let unit = CGFloat(pixels) / 1024
    let tile = NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185 * unit, yRadius: 185 * unit)
    NSGradient(
        starting: NSColor(srgbRed: 0.36, green: 0.68, blue: 0.98, alpha: 1),
        ending: NSColor(srgbRed: 0.12, green: 0.36, blue: 0.78, alpha: 1))!.draw(in: shape, angle: -90)
    glyph.draw(in: tile.insetBy(dx: 130 * unit, dy: 130 * unit))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let folder = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID().uuidString).iconset")
defer { try? FileManager.default.removeItem(at: folder) }
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try png(pixels: size).write(to: folder.appending(path: "icon_\(size)x\(size).png"))
    try png(pixels: size * 2).write(to: folder.appending(path: "icon_\(size)x\(size)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", folder.path, "-o", output]
try iconutil.run()
iconutil.waitUntilExit()
if iconutil.terminationStatus != 0 { fail("iconutil exit code \(iconutil.terminationStatus)") }
print("Created \(output)")
