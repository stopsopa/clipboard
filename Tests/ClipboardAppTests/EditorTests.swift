import AppKit
import ClipboardCore
import Testing
@testable import ClipboardApp

/*
 The editor driven like by a user: mouse and key events go to a canvas in a window which is never
 shown, and the document is checked afterwards. An image of 400 x 300 is fitted into the view
 at its real size, so one point of the mouse is one pixel.
 */
@MainActor @Suite struct EditorTests {
    let model: EditorModel
    let canvas: CanvasView
    let window: NSWindow

    init() {
        model = EditorModel(image: Self.image(400, 300), originalBytes: 1)
        canvas = CanvasView(model: model)
        // 24 points of margin around the image.
        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 448, height: 348), styleMask: .borderless, backing: .buffered,
            defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
    }

    static func image(_ width: Int, _ height: Int) -> CGImage {
        let context = ImageCodec.context(width: width, height: height)!
        context.setFillColor(CGColor(red: 1, green: 0.5, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: CGPoint(x: x + 24, y: 348 - (y + 24)), modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    /// Places in the image, as it lies when the drag begins. Command: no snapping, so that
    /// the numbers of the tests are the numbers of the result.
    private func drag(_ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat), _ flags: NSEvent.ModifierFlags = .command) {
        canvas.mouseDown(with: mouse(.leftMouseDown, from.0, from.1, flags))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, (from.0 + to.0) / 2, (from.1 + to.1) / 2, flags))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, to.0, to.1, flags))
        canvas.mouseUp(with: mouse(.leftMouseUp, to.0, to.1, flags))
    }

    private func key(_ code: UInt16, _ characters: String = "", _ flags: NSEvent.ModifierFlags = []) {
        canvas.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
            keyCode: code)!)
    }

    private let enter: UInt16 = 36, escape: UInt16 = 53, delete: UInt16 = 51

    @Test func pastedImageEnlargesTheCanvas() {
        model.paste(Self.image(100, 100), at: CGPoint(x: 200, y: 150))
        #expect(model.layer?.bounds == CGRect(x: 150, y: 100, width: 100, height: 100))
        drag((200, 150), (380, 150))
        #expect(model.visible == CGRect(x: 0, y: 0, width: 430, height: 300))
        #expect(model.document.canvas.width == 400)
        key(enter)
        #expect(model.layer == nil && model.document.canvas.width == 430)
        model.undo()
        #expect(model.document.canvas.width == 400 && !model.hasChanges)
        model.redo()
        #expect(model.document.canvas.width == 430)
    }

    @Test func modifiersOnAPastedImage() {
        func paste() {
            model.cancelLayer()
            model.paste(Self.image(100, 100), at: CGPoint(x: 200, y: 150))
        }
        paste()
        // A corner keeps the ratio, Shift frees it. A side stretches, with and without Shift.
        drag((250, 200), (270, 200))
        #expect(model.layer?.bounds == CGRect(x: 150, y: 100, width: 120, height: 120))
        paste()
        drag((250, 200), (270, 230), [.shift, .command])
        #expect(model.layer?.bounds == CGRect(x: 150, y: 100, width: 120, height: 130))
        paste()
        drag((250, 150), (270, 150))
        #expect(model.layer?.bounds == CGRect(x: 150, y: 100, width: 120, height: 100))
        paste()
        drag((250, 150), (270, 150), [.shift, .command])
        #expect(model.layer?.bounds == CGRect(x: 150, y: 100, width: 120, height: 100))
        paste()
        drag((250, 200), (230, 190), .control)
        #expect(model.layer?.bounds == CGRect(x: 150, y: 100, width: 80, height: 90))
        #expect(model.layer?.clip == CGRect(x: 0, y: 0, width: 80, height: 90))
        paste()
        drag((250, 200), (150, 200), [.option, .shift])
        #expect(abs((model.layer?.angle ?? 0) - .pi / 2) < 0.001)
        // A click beside it changes nothing.
        drag((20, 20), (20, 20))
        #expect(model.layer != nil)
    }

    @Test func snapsToTheEdge() {
        model.paste(Self.image(100, 100), at: CGPoint(x: 200, y: 150))
        drag((200, 150), (346, 220), [])
        #expect(model.layer?.bounds.maxX == 400)
    }

    @Test func undoGoesBackStepByStepBeforePlacing() {
        model.paste(Self.image(100, 100), at: CGPoint(x: 200, y: 150))
        let pasted = CGRect(x: 150, y: 100, width: 100, height: 100)
        drag((200, 150), (220, 150))
        drag((270, 200), (290, 220))
        for value in [10.0, 30, 50] { model.areaBlur = value }
        model.turn(.flipHorizontal)
        // A click without a drag is no step.
        drag((220, 150), (220, 150))
        model.undo()
        #expect(abs(model.areaBlur - 50) < 0.001)
        model.undo()
        #expect(model.areaBlur == 0 && model.layer?.bounds == CGRect(x: 170, y: 100, width: 120, height: 120))
        model.undo()
        #expect(model.layer?.bounds == pasted.offsetBy(dx: 20, dy: 0))
        model.undo()
        #expect(model.layer?.bounds == pasted)
        model.redo()
        #expect(model.layer?.bounds == pasted.offsetBy(dx: 20, dy: 0))
        // A new change ends what could be done again.
        drag((220, 150), (220, 160))
        #expect(!model.canRedoNow)
        model.undo()
        model.undo()
        #expect(model.layer?.bounds == pasted)
        model.undo()
        #expect(model.layer == nil && !model.hasChanges)
    }

    @Test func undoOfAMovedAreaBringsTheSelectionBack() {
        model.tool = .area
        drag((50, 50), (150, 150))
        let area = model.selection
        drag((100, 100), (120, 100))
        drag((120, 100), (140, 100))
        model.undo()
        #expect(model.layer?.bounds.minX == 70)
        model.undo()
        #expect(model.layer == nil && model.selection == area && !model.hasChanges)
    }

    private func write(_ text: String) {
        canvas.subviews.compactMap { $0 as? NSTextField }.first?.stringValue = text
        // A click elsewhere ends the writing, with a tool which adds nothing.
        model.tool = .select
        drag((395, 295), (395, 295))
    }

    @Test func blurBoxRotatesAndResizes() {
        model.tool = .redact
        drag((100, 100), (200, 140))
        // The knob is 26 points above the top side; to the right of the middle it is a quarter turn.
        drag((150, 74), (196, 120), [.shift, .command])
        #expect(model.shapes.count == 1 && abs(model.shapes[0].angle - .pi / 2) < 0.001)
        #expect(abs(model.shapes[0].bounds.width - 40) < 0.001 && abs(model.shapes[0].bounds.height - 100) < 0.001)
        // Its right side looks down.
        drag((150, 170), (150, 190))
        #expect(abs(model.shapes[0].bounds.maxY - 190) < 0.001 && abs(model.shapes[0].bounds.minY - 70) < 0.001)
        model.undo()
        model.undo()
        #expect(model.shapes[0].angle == 0 && model.shapes[0].frame == CGRect(x: 100, y: 100, width: 100, height: 40))
    }

    @Test func rotatingKeepsAllOfTheImageInSight() {
        model.selectAll()
        let canvasBefore = canvas.toView(CGPoint(x: 400, y: 0)).x - canvas.toView(.zero).x
        func step(_ x: CGFloat, _ y: CGFloat) {
            canvas.mouseDragged(with: mouse(.leftMouseDragged, x, y, [.option, .shift]))
        }
        func fits() -> Bool {
            let area = model.visible
            return [area.origin, CGPoint(x: area.maxX, y: area.maxY)].map { canvas.toView($0) }
                .allSatisfy { canvas.bounds.insetBy(dx: 20, dy: 20).contains($0) }
        }
        // The right side, a quarter turn around the middle in steps, and back.
        canvas.mouseDown(with: mouse(.leftMouseDown, 400, 150, .option))
        for (place, angle) in [((341, 291), 45.0), ((200, 350), 90), ((341, 291), 45)] as [((CGFloat, CGFloat), Double)] {
            step(place.0, place.1)
            #expect(abs((model.layer?.angle ?? 0) * 180 / .pi - angle) < 0.001)
            #expect(fits() && model.visible.height > 300)
        }
        step(400, 150)
        #expect(canvas.toView(CGPoint(x: 400, y: 0)).x - canvas.toView(.zero).x == canvasBefore)
        canvas.mouseUp(with: mouse(.leftMouseUp, 400, 150, [.option, .shift]))
    }

    @Test func canvasFitsTightlyAroundEverything() {
        model.selectAll()
        drag((400, 300), (200, 150))
        #expect(model.visible == CGRect(x: 0, y: 0, width: 200, height: 150))
        // Rotated too: the corners touch the edges while it shrinks.
        guard var layer = model.layer else { return }
        layer.angle = -.pi / 4
        layer.resize(.topRight, by: CGSize(width: -60, height: 0), keepRatio: true)
        model.setLayer(layer)
        #expect(model.visible == layer.pixelBounds)
        key(enter)
        #expect(model.document.canvas == layer.pixelBounds)
        model.undo()
        #expect(model.document.canvas == CGRect(x: 0, y: 0, width: 400, height: 300))

        // With something left beside it the canvas stays.
        model.tool = .area
        model.selection = CGRect(x: 0, y: 0, width: 200, height: 300)
        drag((200, 300), (100, 150))
        #expect(model.visible == model.document.canvas && model.visible.width == 400)
    }

    @Test(arguments: [EditorTool.line, .arrow, .rectangle, .oval, .highlighter, .redact, .spotlight, .badge, .stamp])
    func drawnShapeIsSelectedAndCanBeResized(_ tool: EditorTool) {
        model.tool = tool
        drag((100, 100), (200, 160))
        #expect(model.tool == .select && model.selectedID == model.shapes.first?.id)
        guard let before = model.shapes.first else { return }
        let corner = before.hasHandles ? before.point(of: .bottomRight) : before.end
        // Also where the comparison bar lies over it.
        model.compare = corner.x / 400
        drag((corner.x, corner.y), (corner.x + 30, corner.y + 30))
        #expect(model.shapes.count == 1)
        let after = model.shapes[0]
        #expect(abs(after.bounds.maxX - before.bounds.maxX - 30) < 0.01)
        #expect(abs(after.bounds.maxY - before.bounds.maxY - 30) < 0.01)
        #expect(before.hasHandles == false || abs(after.bounds.minX - before.bounds.minX) < 0.01)
        model.undo()
        #expect(model.shapes[0] == before)
    }

    @Test func eraserStaysForTheNextStroke() {
        model.tool = .eraser
        drag((100, 20), (100, 120))
        #expect(model.tool == .eraser)
    }

    @Test func clickInsideASpotlightPicksIt() {
        model.tool = .arrow
        drag((120, 120), (160, 120))
        let arrow = model.selectedID
        model.tool = .spotlight
        drag((50, 50), (300, 250))
        let spotlight = model.selectedID
        drag((380, 280), (380, 280))
        #expect(model.selectedID == nil)
        drag((200, 200), (200, 200))
        #expect(model.selectedID == spotlight)
        // What it points at can be picked too, though it lies under it.
        drag((140, 120), (140, 120))
        #expect(model.selectedID == arrow)
    }

    @Test func textIsWrittenInADrawnBox() {
        model.tool = .text
        drag((50, 50), (170, 90))
        write("several words which need more than one line")
        #expect(model.shapes.count == 1)
        let first = model.shapes[0].bounds
        #expect(first.origin == CGPoint(x: 50, y: 50) && first.width == 120 && first.height > 40)

        // The right side, in the middle of its height; the outline is 3 points outside.
        model.select(model.shapes[0].id)
        drag((173, first.midY), (273, first.midY))
        #expect(model.shapes[0].bounds.width == 220 && model.shapes[0].bounds.height <= first.height)
        model.undo()
        #expect(model.shapes[0].bounds == first)
    }

    private var field: NSTextField? { canvas.subviews.compactMap { $0 as? NSTextField }.first }

    /// Drags the handle at this corner of the field by a distance.
    private func dragFieldCorner(by x: CGFloat, _ y: CGFloat) {
        guard let frame = field?.frame else { return }
        let corner = CGPoint(x: frame.maxX + 1, y: frame.maxY + 1)
        let handle = canvas.subviews.first { $0 is TextHandleView && hypot($0.frame.midX - corner.x, $0.frame.midY - corner.y) < 1 }
        #expect(handle != nil && handle?.acceptsFirstResponder == false)
        handle?.mouseDown(with: mouse(.leftMouseDown, corner.x - 24, corner.y - 24, []))
        handle?.mouseDragged(with: mouse(.leftMouseDragged, corner.x - 24 + x, corner.y - 24 + y, []))
    }

    @Test func boxCanBeChangedWhileWriting() {
        model.tool = .text
        drag((50, 50), (170, 150))
        field?.stringValue = "some words"
        dragFieldCorner(by: 60, 20)
        #expect(field?.stringValue == "some words" && field?.frame.width == 184)
        write("some words")
        #expect(model.shapes.count == 1 && model.shapes[0].bounds == CGRect(x: 50, y: 50, width: 180, height: 120))
        #expect(!canvas.subviews.contains { $0 is TextHandleView })
    }

    /// What the user sees while writing: lines in the live editor of the field, and its width.
    private func liveText() -> (lines: Int, width: CGFloat)? {
        guard let editor = field?.currentEditor() as? NSTextView, let layout = editor.layoutManager,
              let container = editor.textContainer else { return nil }
        layout.ensureLayout(for: container)
        var lines = 0
        layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, _, _ in lines += 1 }
        return (lines, layout.usedRect(for: container).width)
    }

    @Test(arguments: [false, true]) func writtenTextFollowsItsBox(_ startsWithBox: Bool) {
        model.tool = .text
        drag((50, 50), startsWithBox ? (350, 80) : (50, 50))
        let editor = field?.currentEditor() as? NSTextView
        editor?.insertText("several words in a line", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(liveText()?.lines == 1)
        let wide = field?.frame.width ?? 0
        dragFieldCorner(by: 120 - wide, 0)
        #expect(liveText().map { $0.lines >= 2 && $0.width <= 124 } == true, "\(String(describing: liveText()))")
        #expect(field?.currentEditor() === editor && editor?.string == "several words in a line")
        // And back again.
        dragFieldCorner(by: wide - 120, 0)
        #expect(liveText()?.lines == 1)
    }

    @Test func longTextWrapsAtTheEdgeOfTheImage() {
        model.tool = .text
        drag((200, 50), (200, 50))
        field?.stringValue = "a text which is much longer than the room up to the edge of the image"
        canvas.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        write(field?.stringValue ?? "")
        #expect(model.shapes.count == 1 && model.shapes[0].bounds.maxX == 400)
    }

    @Test func clickWritesWithoutABox() {
        model.tool = .text
        drag((50, 50), (50, 50))
        write("short")
        #expect(model.shapes.count == 1 && model.shapes[0].box == .zero)
    }

    @Test func cornerSnapsWithItsRatio() {
        model.paste(Self.image(100, 50), at: CGPoint(x: 200, y: 150))
        // 4 pixels before the bottom edge of the image: the height meets it, the width follows.
        drag((250, 175), (350, 296), [])
        #expect(model.layer?.bounds == CGRect(x: 150, y: 125, width: 350, height: 175))
    }

    @Test func cornerOfASelectedAreaKeepsTheRatio() {
        model.tool = .area
        drag((50, 50), (150, 100))
        drag((150, 100), (190, 100))
        #expect(model.layer?.bounds == CGRect(x: 50, y: 50, width: 140, height: 70))
    }

    @Test func selectedAreaMovesResizesAndErases() {
        model.tool = .area
        drag((50, 50), (150, 150))
        let area = CGRect(x: 50, y: 50, width: 100, height: 100)
        #expect(model.selection == area && !model.hasChanges)
        // Control: only the border.
        drag((150, 150), (170, 160), .control)
        #expect(model.selection == CGRect(x: 50, y: 50, width: 120, height: 110) && model.layer == nil)
        drag((100, 100), (90, 100), .control)
        #expect(model.selection?.minX == 40 && !model.hasChanges)
        // Nothing: the pixels. Esc puts them back.
        drag((100, 100), (120, 100))
        #expect(model.layer?.bounds.minX == 60)
        key(escape)
        #expect(model.layer == nil && model.selection == nil && !model.hasChanges)

        model.selectAll()
        #expect(model.selection == model.document.canvas)
        key(delete)
        #expect(model.canUndo && model.selection == nil)
    }

    @Test func blurOfTheSelectionIsOneStep() {
        model.tool = .area
        drag((50, 50), (150, 150))
        for value in [10.0, 40, 70] { model.areaBlur = value }
        #expect(model.shapes.count == 1 && abs(model.areaBlur - 70) < 0.001)
        model.undo()
        #expect(model.shapes.isEmpty && !model.hasChanges)
    }

    @Test func movedShapeEnlargesTheCanvas() {
        model.tool = .badge
        drag((100, 100), (100, 100))
        #expect(model.selectedBadge == 1 && model.nextBadge == 2)
        let radius = model.shapes[0].bounds.width / 2
        model.tool = .select
        drag((100, 100), (395, 100))
        #expect(model.document.canvas.maxX == (395 + radius).rounded(.up))
        model.undo()
        #expect(model.document.canvas.maxX == 400 && model.shapes[0].start.x == 100)
        key(delete)
        #expect(model.shapes.isEmpty)
    }

    @Test func badgesAreRenumbered() {
        model.tool = .badge
        for x in [50, 150, 250] as [CGFloat] {
            model.tool = .badge
            drag((x, 50), (x, 50))
        }
        model.select(model.shapes[0].id)
        model.deleteSelected()
        model.renumberBadges()
        #expect(model.shapes.map(\.kind) == [.badge(1), .badge(2)] && model.nextBadge == 3)
    }

    @Test func strokesAndEraser() {
        model.tool = .highlighter
        drag((50, 50), (150, 80), .shift)
        #expect(model.shapes.count == 1 && model.shapes[0].points.count == 2)
        #expect(model.shapes[0].color == RGBA.highlighters[0].color)
        model.tool = .eraser
        drag((100, 20), (100, 120))
        // It went over the highlighter, both are pixels now.
        #expect(model.shapes.isEmpty)
        model.undo()
        #expect(model.shapes.count == 1)
    }

    @Test func keysPickToolsAndTheWholeImageTurns() {
        key(4, "h")
        #expect(model.tool == .highlighter)
        key(0, "a", .control)
        #expect(model.tool == .area && model.selection != nil)
        key(escape)
        model.turn(.clockwise)
        #expect(model.document.canvas.size == CGSize(width: 300, height: 400))
    }

    @Test func holdingAtTheEdgeScrollsAndEnlarges() async throws {
        model.paste(Self.image(100, 100), at: CGPoint(x: 200, y: 150))
        let held = mouse(.leftMouseDragged, 420, 150, .command)
        canvas.heldMouse = { _ in held.locationInWindow }
        canvas.mouseDown(with: mouse(.leftMouseDown, 200, 150, .command))
        canvas.mouseDragged(with: held)
        let before = model.visible.maxX
        // Other tests share the main thread, so the timer gets as long as it needs.
        for _ in 0..<200 where model.visible.maxX <= before { try await Task.sleep(for: .milliseconds(25)) }
        #expect(model.visible.maxX > before)
        canvas.mouseUp(with: mouse(.leftMouseUp, 420, 150, .command))
        let after = model.visible.maxX
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.visible.maxX == after)
    }

    /// However long it is held at an edge or outside of the window: the image stays in sight,
    /// and the pasted one can be dragged back over it with the same press.
    @Test(arguments: [(900, 150), (-500, 150), (200, 900), (200, -500)] as [(CGFloat, CGFloat)])
    func scrollingNeverLosesTheImage(_ outside: (CGFloat, CGFloat)) {
        model.paste(Self.image(100, 100), at: CGPoint(x: 200, y: 150))
        var held = mouse(.leftMouseDragged, outside.0, outside.1, .command)
        canvas.heldMouse = { _ in held.locationInWindow }
        canvas.mouseDown(with: mouse(.leftMouseDown, 200, 150, .command))
        canvas.mouseDragged(with: held)
        for _ in 0..<2000 { canvas.autoscrollTick() }
        let size = model.visible.size
        canvas.autoscrollTick()
        #expect(model.visible.size == size && max(size.width, size.height) < 1500)

        let base = model.document.canvas
        let low = canvas.toView(base.origin), high = canvas.toView(CGPoint(x: base.maxX, y: base.maxY))
        let seen = CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
            .intersection(canvas.bounds)
        #expect(seen.width >= 110 && seen.height >= 110)

        // To the middle of what is seen of the image.
        held = mouse(.leftMouseDragged, seen.midX - 24, seen.midY - 24, .command)
        canvas.mouseDragged(with: held)
        #expect(model.layer.map { base.contains($0.center) } == true)
        canvas.mouseUp(with: held)
    }

    @Test func scrollingStopsWhenTheButtonIsUp() {
        model.paste(Self.image(100, 100), at: CGPoint(x: 200, y: 150))
        canvas.heldMouse = { _ in nil }
        canvas.mouseDown(with: mouse(.leftMouseDown, 200, 150, .command))
        canvas.mouseDragged(with: mouse(.leftMouseDragged, 420, 150, .command))
        let before = model.visible
        for _ in 0..<50 { canvas.autoscrollTick() }
        #expect(model.visible == before)
        canvas.mouseUp(with: mouse(.leftMouseUp, 420, 150, .command))
    }
}
