import AppKit
import Carbon.HIToolbox
import ClipboardCore
import ScreenCaptureKit

/*
 The colour picker: the eyedropper button of the popup starts it, a loupe then follows the
 mouse and shows the pixels under it enlarged, with the colour of the pixel in the middle.
 A click takes that colour (AppDelegate copies it and saves it as a colour item), ⎋ or a
 right click cancels.

 How it works:
 1. `start` asks ScreenCaptureKit for the displays and builds one filter per display, which
    leaves out the windows of this app (so the loupe never photographs itself).
 2. A transparent window covers every screen. It takes the click, so the app under the mouse
    doesn't get it, and takes the keyboard for ⎋ without activating this app.
 3. A loop captures a few pixels around the mouse (`grid` x `grid`), again and again, and
    hands them to the loupe. Only this small square is ever read.
 4. `stop` ends the loop and removes the windows.

 The screen is read only between `start` and `stop`: there is no stream running in the
 background. Needs the Screen Recording permission (Settings > Permissions), which is why
 the old CGWindowList functions were no way around it, and they are gone from macOS 15.
 */
@MainActor final class ScreenColorPicker {
    /// Pixels per side shown in the loupe. Odd, so one pixel is in the middle.
    static let grid = 15

    var onPick: ((ColorValue) -> Void)?
    /// Screen Recording is not allowed, nothing was started.
    var onPermissionMissing: (() -> Void)?
    var onFailure: ((String) -> Void)?

    private var overlays: [PickerOverlay] = []
    private let loupe = LoupePanel()
    private var filters: [CGDirectDisplayID: SCContentFilter] = [:]
    private var active = false
    /// Changes at every start and stop, which ends the loop of the picker before.
    private var run = 0
    /// The colour the loupe shows now.
    private var current: ColorValue?
    /// The crosshair cursor was pushed and has to be popped. It is pushed only once the
    /// overlays are shown, and `stop` also runs when the start failed before that.
    private var cursorPushed = false

    func start() {
        guard !active else { return }
        guard Permissions.screenCaptureAllowed else {
            onPermissionMissing?()
            return
        }
        active = true
        run += 1
        let run = run
        Task { @MainActor in
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true)
                guard run == self.run else { return }
                let own = content.applications.filter {
                    $0.processID == ProcessInfo.processInfo.processIdentifier
                }
                filters = Dictionary(
                    content.displays.map {
                        ($0.displayID, SCContentFilter(display: $0, excludingApplications: own, exceptingWindows: []))
                    },
                    uniquingKeysWith: { first, _ in first })
                showOverlays()
                while run == self.run {
                    try await sample(run: run)
                    try? await Task.sleep(for: .milliseconds(15))
                }
            } catch {
                guard run == self.run else { return }
                stop()
                onFailure?("Colour picker: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        guard active else { return }
        active = false
        run += 1
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
        loupe.orderOut(nil)
        filters = [:]
        current = nil
        if cursorPushed { NSCursor.pop() }
        cursorPushed = false
    }

    private func showOverlays() {
        overlays = NSScreen.screens.map { screen in
            let overlay = PickerOverlay(screen: screen)
            overlay.onPick = { [weak self] in self?.pick() }
            overlay.onCancel = { [weak self] in self?.stop() }
            return overlay
        }
        let mouse = NSEvent.mouseLocation
        for overlay in overlays { overlay.orderFrontRegardless() }
        // The one under the mouse takes the keyboard, for ⎋.
        (overlays.first { NSMouseInRect(mouse, $0.frame, false) } ?? overlays.first)?.makeKey()
        NSCursor.crosshair.push()
        cursorPushed = true
    }

    private func pick() {
        let color = current
        stop()
        if let color { onPick?(color) }
    }

    /// Captures the square of pixels around the mouse and shows it in the loupe.
    private func sample(run: Int) async throws {
        // Global coordinates with the origin top left, the same CGDisplayBounds uses.
        guard let mouse = CGEvent(source: nil)?.location else { return }
        let size = Self.grid, half = size / 2
        guard let display = filters.keys.first(where: { CGDisplayBounds($0).contains(mouse) }),
              let filter = filters[display],
              let screen = NSScreen.screens.first(where: {
                  $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID == display
              }) else { return }
        let bounds = CGDisplayBounds(display), scale = screen.backingScaleFactor
        let wide = Int((bounds.width * scale).rounded()), high = Int((bounds.height * scale).rounded())
        guard wide >= size, high >= size else { return }

        // The pixel under the mouse, and the square around it moved to stay on the display,
        // so at an edge the marked pixel leaves the middle of the loupe.
        let pixelX = min(max(Int(((mouse.x - bounds.minX) * scale).rounded(.down)), 0), wide - 1)
        let pixelY = min(max(Int(((mouse.y - bounds.minY) * scale).rounded(.down)), 0), high - 1)
        let left = min(max(pixelX - half, 0), wide - size), top = min(max(pixelY - half, 0), high - size)

        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(
            x: CGFloat(left) / scale, y: CGFloat(top) / scale,
            width: CGFloat(size) / scale, height: CGFloat(size) / scale)
        config.width = size
        config.height = size
        config.showsCursor = false
        config.colorSpaceName = CGColorSpace.sRGB
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard run == self.run, let pixels = Self.pixels(of: image) else { return }

        let column = pixelX - left, row = pixelY - top, index = (row * size + column) * 4
        let color = ColorValue(red: pixels[index], green: pixels[index + 1], blue: pixels[index + 2])
        current = color
        loupe.show(pixels: pixels, marked: (column, row), color: color, at: NSEvent.mouseLocation)
    }

    /// The image as sRGB bytes: red, green, blue, unused; rows from the top.
    private static func pixels(of image: CGImage) -> [UInt8]? {
        let size = grid
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let data = context.data else { return nil }
        return Array(UnsafeBufferPointer(
            start: data.assumingMemoryBound(to: UInt8.self), count: size * size * 4))
    }
}

extension ColorValue {
    var nsColor: NSColor {
        NSColor(
            srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    }
}

/// Covers one screen while a colour is picked. Almost invisible, but it takes the mouse and
/// the keyboard, so nothing under it is clicked. The windows of this app are not captured,
/// so it doesn't change the colours.
private final class PickerOverlay: NSPanel {
    var onPick: (() -> Void)?
    var onCancel: (() -> Void)?

    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        isOpaque = false
        // A fully transparent window would let the clicks through.
        backgroundColor = NSColor.black.withAlphaComponent(0.01)
        hasShadow = false
        ignoresMouseEvents = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = CrosshairView()
    }

    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        // Taken on mouse up, so the app under the mouse gets no half of a click.
        case .leftMouseUp: onPick?()
        case .rightMouseUp: onCancel?()
        case .keyDown: if Int(event.keyCode) == kVK_Escape { onCancel?() }
        case .leftMouseDown, .rightMouseDown, .keyUp: break
        default: super.sendEvent(event)
        }
    }
}

private final class CrosshairView: NSView {
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
}

/// The loupe next to the mouse: the pixels enlarged, the one under the mouse framed, and
/// below them the colour of that pixel with its text. Never takes the mouse or the keyboard.
private final class LoupePanel: NSPanel {
    private static let distance: CGFloat = 18
    private let loupe = LoupeView()

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: LoupeView.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        contentView = loupe
    }

    override var canBecomeKey: Bool { false }

    /// `mouse` in screen coordinates of AppKit (origin bottom left).
    func show(pixels: [UInt8], marked: (column: Int, row: Int), color: ColorValue, at mouse: NSPoint) {
        loupe.pixels = pixels
        loupe.marked = marked
        loupe.color = color
        loupe.needsDisplay = true

        // Right below the mouse, on the other side of it where the screen ends.
        let size = LoupeView.size, gap = Self.distance
        let area = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }?.frame
        var origin = NSPoint(x: mouse.x + gap, y: mouse.y - gap - size.height)
        if let area {
            if origin.x + size.width > area.maxX { origin.x = mouse.x - gap - size.width }
            if origin.y < area.minY { origin.y = mouse.y + gap }
        }
        setFrameOrigin(origin)
        if !isVisible { orderFrontRegardless() }
    }
}

private final class LoupeView: NSView {
    private static let cell: CGFloat = 10
    private static let side = CGFloat(ScreenColorPicker.grid) * cell
    private static let labelHeight: CGFloat = 26
    static let size = NSSize(width: side, height: side + labelHeight)

    var pixels: [UInt8] = []
    var marked = (column: 0, row: 0)
    var color: ColorValue?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let count = ScreenColorPicker.grid, cell = Self.cell
        guard pixels.count >= count * count * 4, let color else { return }
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).addClip()

        for row in 0..<count {
            for column in 0..<count {
                let index = (row * count + column) * 4
                ColorValue(red: pixels[index], green: pixels[index + 1], blue: pixels[index + 2]).nsColor.setFill()
                NSRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell).fill()
            }
        }

        // The pixel which is taken: a black and a white frame, visible on any colour.
        let frame = NSRect(
            x: CGFloat(marked.column) * cell, y: CGFloat(marked.row) * cell, width: cell, height: cell)
        NSColor.black.setStroke()
        NSBezierPath(rect: frame.insetBy(dx: -1.5, dy: -1.5)).stroke()
        NSColor.white.setStroke()
        NSBezierPath(rect: frame.insetBy(dx: -0.5, dy: -0.5)).stroke()

        let label = NSRect(x: 0, y: Self.side, width: bounds.width, height: Self.labelHeight)
        color.nsColor.setFill()
        label.fill()
        let text = NSAttributedString(string: color.hex, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .medium),
            .foregroundColor: color.luminance > 0.4 ? NSColor.black : NSColor.white,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: label.midX - size.width / 2, y: label.midY - size.height / 2))

        NSColor.black.withAlphaComponent(0.6).setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        border.lineWidth = 1
        border.stroke()
    }
}
