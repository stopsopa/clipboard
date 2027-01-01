import ClipboardCore
import SwiftUI

enum EditorTool: String, CaseIterable, Identifiable {
    case select, area, line, arrow, rectangle, oval, text, highlighter, redact, badge, stamp, spotlight, eraser, crop

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .area: "rectangle.dashed"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .oval: "circle"
        case .text: "textformat"
        case .highlighter: "highlighter"
        case .redact: "checkerboard.rectangle"
        case .badge: "1.circle"
        case .stamp: "checkmark.seal"
        case .spotlight: "viewfinder"
        case .eraser: "eraser"
        case .crop: "crop"
        }
    }

    /// The key which picks the tool while the canvas has the keyboard.
    var key: String {
        switch self {
        case .select: "v"
        case .area: "m"
        case .line: "l"
        case .arrow: "a"
        case .rectangle: "r"
        case .oval: "o"
        case .text: "t"
        case .highlighter: "h"
        case .redact: "b"
        case .badge: "n"
        case .stamp: "s"
        case .spotlight: "f"
        case .eraser: "e"
        case .crop: "c"
        }
    }

    var label: String {
        let name = switch self {
        case .select: "Select and move"
        case .area: "Select an area"
        case .line: "Line (Shift: straight)"
        case .arrow: "Arrow (Shift: straight)"
        case .rectangle: "Rectangle (Shift: square)"
        case .oval: "Oval (Shift: circle)"
        case .text: "Text"
        case .highlighter: "Highlighter (Shift: straight)"
        case .redact: "Pixelate / blur"
        case .badge: "Numbered badge"
        case .stamp: "Stamp"
        case .spotlight: "Spotlight"
        case .eraser: "Eraser"
        case .crop: "Crop (keeps the ratio, Shift frees it)"
        }
        return "\(name) · \(key.uppercased())"
    }
}

/// Settings of the tools which have more than a colour and a thickness. They change the
/// selected shape, and the next ones.
struct ToolOptions: Equatable {
    var highlight = RGBA.highlighters[0].color
    /// Thickness of the strokes of the highlighter, the eraser and the redaction brush.
    var brushWidth: CGFloat
    var redaction = Annotation.Redaction.pixelate
    var redactBrush = false
    /// Side of a block or radius of the blur, in pixels.
    var redactAmount: CGFloat
    var stamp = Annotation.Stamp.check
    var ellipse = false
    var gradient: CGFloat = 0.3
    var dim: CGFloat = 0.5
    var spotlightBlur: CGFloat
    var spotlightBorder = true
}

/// Lets a value which is safe to read from any thread cross into a background closure.
struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
}

/// Everything the image editor changes. Nothing reaches the database before `export`:
/// shapes stay separate objects and the crop is only a frame, both in pixels of the original.
///
/// What a selected area or a pasted image goes through:
/// 1. `selection` is only a border, nothing has happened to the pixels
/// 2. `layer` floats over the image: a pasted one, or the pixels of the selection once they are
///    moved, resized or rotated. `beforeLayer` is the document to go back to
///    when it is given up. Every change of the layer is a step of its own (`layerUndo`),
///    these steps end with the layer
/// 3. `placeLayer` paints it into the image (one undo step), `cancelLayer` gives it up
@MainActor final class EditorModel: ObservableObject {
    struct Encoded {
        let bytes: Int
        let width: Int
        let height: Int
        let image: CGImage?
        /// The area it shows, to draw it in the right place while the canvas grows.
        let area: CGRect
    }

    let originalBytes: Int
    /// The area of the image as it was opened, the measure for the ranges of the sliders.
    let full: CGRect
    var onSave: (() -> Void)?

    @Published var document: ImageDocument { didSet { scheduleEncode() } }
    /// The selected area, always inside the canvas.
    @Published var selection: CGRect? { didSet { if selection != oldValue { selectionBlurID = nil } } }
    @Published private(set) var layer: FloatingLayer? {
        didSet {
            if layer == nil { forgetLayerSteps() }
            scheduleEncode()
        }
    }
    @Published private var layerUndo: [FloatingLayer] = []
    @Published private var layerRedo: [FloatingLayer] = []
    /// The selection the layer was taken from, nil for a pasted image.
    private var liftedFrom: CGRect?
    /// The last step is a drag of the blur slider, which goes on as the same step.
    private var blurringLayer = false
    private var beforeLayer: ImageDocument?
    /// The blur made with the slider for the current selection.
    private var selectionBlurID: UUID?
    @Published var options: ToolOptions { didSet { applyStyle() } }
    /// The frame being adjusted while the crop tool is active.
    @Published var pendingCrop: CGRect?
    @Published private(set) var selectedID: UUID?
    @Published var tool = EditorTool.select { didSet { toolChanged() } }
    @Published var color = RGBA.red { didSet { applyStyle() } }
    @Published var lineWidth: CGFloat { didSet { applyStyle() } }
    @Published var fontSize: CGFloat { didSet { applyStyle() } }
    @Published var quality = 60.0 { didSet { scheduleEncode() } }
    @Published var scale = 100.0 { didSet { scheduleEncode() } }
    @Published var format = ImageFormat.avif { didSet { scheduleEncode() } }
    /// What Save would write now. Lags a moment behind the controls.
    @Published private(set) var encoded: Encoded?
    /// Where the comparison bar stands, from 0 (left edge) to 1 (right edge). Left of it the
    /// canvas shows the image as it is edited, right of it `encoded`: what the chosen format,
    /// quality and size make of it.
    @Published var compare: Double
    /// Called when the user has moved the bar, to remember the place for the next window.
    var onCompareChanged: ((Double) -> Void)?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published var error: String?

    private var undoStack: [ImageDocument] = []
    private var redoStack: [ImageDocument] = []
    private var styleCheckpoint: UUID?
    private var loadingStyle = false
    private var generation = 0
    private let encoder = DispatchQueue(label: "clipboard.editor.encode", qos: .userInitiated)

    init(image: CGImage, originalBytes: Int, compare: Double = 0.9) {
        document = ImageDocument(image: image)
        self.originalBytes = originalBytes
        self.compare = min(max(compare, 0), 1)
        full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // Screenshots of retina screens are large, a fixed thickness would be a hairline on them.
        let side = CGFloat(max(image.width, image.height))
        lineWidth = max(2, (side / 300).rounded())
        fontSize = max(14, (side / 35).rounded())
        options = ToolOptions(
            brushWidth: max(12, (side / 45).rounded()), redactAmount: max(8, (side / 100).rounded()),
            spotlightBlur: (side / 300).rounded())
        scheduleEncode()
    }

    var shapes: [Annotation] {
        get { document.shapes }
        set { document.shapes = newValue }
    }
    /// The part of the image which is kept, with the room a floating layer needs around it.
    var visible: CGRect {
        guard let layer else { return document.canvas }
        return document.canvas.union(layer.pixelBounds)
    }
    var hasChanges: Bool { !undoStack.isEmpty || layer != nil }
    /// The strongest blur and the largest block of pixels.
    var maxAmount: CGFloat { max(40, max(full.width, full.height) / 25) }

    var outputSize: (width: Int, height: Int) {
        (max(1, Int((visible.width * scale / 100).rounded())), max(1, Int((visible.height * scale / 100).rounded())))
    }

    /// The smallest scale which still gives 1 pixel on the longer side of the visible part.
    var minScale: Double { 100 / max(1, max(visible.width, visible.height)) }

    // MARK: Shapes

    func shape(_ id: UUID?) -> Annotation? { shapes.first { $0.id == id } }

    func update(_ id: UUID, _ change: (inout Annotation) -> Void) {
        if let index = shapes.firstIndex(where: { $0.id == id }) { change(&shapes[index]) }
    }

    func remove(_ id: UUID) {
        shapes.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
    }

    /// Selecting a shape shows its colour and sizes in the toolbar.
    func select(_ id: UUID?) {
        selectedID = id
        guard let shape = shape(id) else { return }
        loadingStyle = true
        switch shape.kind {
        case .highlighter:
            options.highlight = shape.color
            options.brushWidth = shape.lineWidth
        case .redact(let redaction, let brush):
            options.redaction = redaction
            options.redactAmount = shape.amount
            if brush { options.brushWidth = shape.lineWidth }
        case .stamp(let stamp):
            options.stamp = stamp
            fontSize = shape.fontSize
        case .spotlight(let ellipse):
            options.ellipse = ellipse
            options.gradient = shape.gradient
            options.dim = shape.dim
            options.spotlightBlur = shape.amount
            options.spotlightBorder = shape.border
            color = shape.color
            lineWidth = shape.lineWidth
        default:
            color = shape.color
            lineWidth = shape.lineWidth
            fontSize = shape.fontSize
        }
        loadingStyle = false
    }

    func deleteSelected() {
        if let layer {
            if !layer.isNew, let beforeLayer {
                // Its pixels are already cut out of the image, they just don't come back.
                checkpoint(beforeLayer)
                self.layer = nil
                self.beforeLayer = nil
            } else {
                cancelLayer()
            }
            return
        }
        if let selection {
            checkpoint()
            document.clear(selection)
            self.selection = nil
            return
        }
        guard let selectedID else { return }
        checkpoint()
        remove(selectedID)
    }

    /// Turns the selected shape into pixels of the image, so that the eraser works on it alone.
    func rasterizeSelected() {
        guard let selectedID else { return }
        checkpoint()
        document.rasterize([selectedID])
        self.selectedID = nil
    }

    /// A shape in the current style, for the tool which draws `kind`.
    func newShape(_ kind: Annotation.Kind, at point: CGPoint) -> Annotation {
        var shape = Annotation(kind: kind, start: point, end: point)
        style(&shape)
        return shape
    }

    private func style(_ shape: inout Annotation) {
        switch shape.kind {
        case .highlighter:
            shape.color = options.highlight
            shape.lineWidth = options.brushWidth
        case .redact(_, let brush):
            shape.kind = .redact(options.redaction, brush: brush)
            shape.amount = options.redactAmount
            shape.lineWidth = options.brushWidth
        case .eraser:
            shape.lineWidth = options.brushWidth
        case .stamp:
            shape.kind = .stamp(options.stamp)
            shape.fontSize = fontSize
        case .spotlight:
            shape.kind = .spotlight(ellipse: options.ellipse)
            shape.gradient = options.gradient
            shape.dim = options.dim
            shape.amount = options.spotlightBlur
            shape.border = options.spotlightBorder
            shape.color = color
            shape.lineWidth = lineWidth
        default:
            shape.color = color
            shape.lineWidth = lineWidth
            shape.fontSize = fontSize
        }
    }

    // MARK: Badges

    private func number(of shape: Annotation) -> Int? {
        if case .badge(let number) = shape.kind { return number }
        return nil
    }

    var nextBadge: Int { (shapes.compactMap(number(of:)).max() ?? 0) + 1 }
    var selectedBadge: Int? { shape(selectedID).flatMap(number(of:)) }

    func setSelectedBadge(_ number: Int) {
        guard let selectedID, selectedBadge != nil, number >= 0 else { return }
        checkpoint()
        update(selectedID) { $0.kind = .badge(number) }
    }

    /// Closes the gaps: 1, 2, 3... in the order of the present numbers.
    func renumberBadges() {
        let order = shapes.filter { number(of: $0) != nil }.sorted { number(of: $0)! < number(of: $1)! }
        guard !order.isEmpty else { return }
        checkpoint()
        var next = document
        for (index, badge) in order.enumerated() {
            if let place = next.shapes.firstIndex(where: { $0.id == badge.id }) {
                next.shapes[place].kind = .badge(index + 1)
            }
        }
        document = next
    }

    // MARK: Selected area and floating layer

    func selectAll() {
        if layer != nil { return }
        tool = .area
        select(nil)
        selection = document.canvas
    }

    /// A pasted image, floating around `center` until it is placed.
    func paste(_ image: CGImage, at center: CGPoint) {
        placeLayer()
        let pasted = FloatingLayer(image: image, center: center, isNew: true)
        guard ImageDocument.fits(document.canvas.union(pasted.pixelBounds)) else {
            error = "The pasted image is too large."
            return
        }
        error = nil
        tool = .area
        select(nil)
        selection = nil
        beforeLayer = document
        layer = pasted
    }

    /// Takes the pixels of the selection out of the image (or a copy of them), to move them.
    func liftSelection(copy: Bool = false) {
        guard layer == nil, let selection else { return }
        var next = document
        guard let lifted = next.lift(selection, copy: copy) else { return }
        beforeLayer = document
        if !copy { document = next }
        self.selection = nil
        layer = lifted
        liftedFrom = selection
    }

    /// Call after a change of the layer, with the layer before it: makes one undo step of it.
    func recordLayerStep(from before: FloatingLayer) {
        guard let layer, !layer.looksLike(before) else { return }
        layerUndo.append(before)
        layerRedo = []
        blurringLayer = false
    }

    private func undoLayerStep() {
        guard let layer, let before = layerUndo.popLast() else { return cancelLayer() }
        if layerUndo.isEmpty, let area = liftedFrom {
            // Taking the pixels out was no step the user has seen, so it goes back with the first one.
            cancelLayer()
            selection = area
            return
        }
        layerRedo.append(layer)
        blurringLayer = false
        self.layer = before
    }

    private func forgetLayerSteps() {
        layerUndo = []
        layerRedo = []
        liftedFrom = nil
        blurringLayer = false
    }

    var canUndoNow: Bool { layer != nil || canUndo }
    var canRedoNow: Bool { layer == nil ? canRedo : !layerRedo.isEmpty }

    /// Ignored when the image would get too large with it.
    func setLayer(_ changed: FloatingLayer) {
        guard layer != nil else { return }
        var changed = changed
        changed.align()
        guard ImageDocument.fits(document.canvas.union(changed.pixelBounds)) else { return }
        layer = changed
    }

    func placeLayer() {
        guard let layer, let beforeLayer else { return }
        checkpoint(beforeLayer)
        self.layer = nil
        self.beforeLayer = nil
        document.embed(layer)
    }

    func cancelLayer() {
        guard let beforeLayer else { return }
        layer = nil
        self.beforeLayer = nil
        document = beforeLayer
    }

    /// Blur of the selected area, from 0 to 100.
    var areaBlur: Double {
        get { Double((layer?.blur ?? shape(selectionBlurID)?.amount ?? 0) / maxAmount * 100) }
        set {
            let radius = CGFloat(newValue) / 100 * maxAmount
            if let before = layer {
                var changed = before
                changed.setBlur(radius)
                layer = changed
                if !blurringLayer {
                    recordLayerStep(from: before)
                    blurringLayer = !changed.looksLike(before)
                }
            } else if let id = selectionBlurID, shape(id) != nil {
                if radius > 0 { update(id) { $0.amount = radius } } else { remove(id) }
            } else if let selection, radius > 0 {
                // An object like the ones of the redaction tool, one undo step for all of the slider.
                checkpoint()
                var blur = Annotation(
                    kind: .redact(.blur, brush: false), start: selection.origin,
                    end: CGPoint(x: selection.maxX, y: selection.maxY))
                blur.amount = radius
                shapes.append(blur)
                selectionBlurID = blur.id
            }
        }
    }

    /// Flips or turns the selected area, or the whole image when there is none.
    func turn(_ turn: ImageTurn) {
        liftSelection()
        if let before = layer {
            var changed = before
            changed.turn(turn)
            setLayer(changed)
            recordLayerStep(from: before)
        } else {
            if tool == .crop { tool = .select }
            checkpoint()
            document.turn(turn)
        }
    }

    func cropToSelection() {
        guard let selection else { return }
        checkpoint()
        document.canvas = selection
        self.selection = nil
    }

    /// The toolbar changes the selected shape, and the style of the next ones.
    private func applyStyle() {
        guard !loadingStyle, let selectedID, var changed = shape(selectedID) else { return }
        style(&changed)
        guard changed != shape(selectedID) else { return }
        // One undo step for a whole drag of a slider.
        if styleCheckpoint != selectedID {
            checkpoint()
            styleCheckpoint = selectedID
        }
        update(selectedID) { $0 = changed }
    }

    // MARK: Crop

    private func toolChanged() {
        if tool != .area {
            placeLayer()
            selection = nil
        }
        pendingCrop = tool == .crop ? visible : nil
        if tool == .crop { selectedID = nil }
    }

    func applyCrop() {
        if let pendingCrop {
            let frame = pendingCrop.integral.intersection(visible)
            if frame != visible && frame.width >= 1 && frame.height >= 1 {
                checkpoint()
                document.canvas = frame
            }
        }
        tool = .select
    }

    // MARK: Undo

    /// Call before a change, to make it undoable. `state` is the document before the change.
    func checkpoint(_ state: ImageDocument? = nil) {
        undoStack.append(state ?? document)
        redoStack = []
        styleCheckpoint = nil
        limitUndo()
        updateUndoState()
    }

    /// A step which painted into the image holds a whole bitmap. The oldest steps go when
    /// all of them together take too much memory.
    private func limitUndo() {
        var images = Set<ObjectIdentifier>(), bytes = 0
        for (index, step) in undoStack.enumerated().reversed()
        where images.insert(ObjectIdentifier(step.image)).inserted {
            bytes += step.image.bytesPerRow * step.image.height
            if bytes > 1_000_000_000 && index < undoStack.count - 1 {
                undoStack.removeFirst(index + 1)
                return
            }
        }
    }

    func undo() {
        // What was done to a layer goes back one by one, then the layer itself.
        if layer != nil { return undoLayerStep() }
        guard let snapshot = undoStack.popLast() else { return }
        redoStack.append(document)
        restore(snapshot)
    }

    func redo() {
        if let layer {
            guard let next = layerRedo.popLast() else { return }
            layerUndo.append(layer)
            blurringLayer = false
            self.layer = next
            return
        }
        guard let snapshot = redoStack.popLast() else { return }
        undoStack.append(document)
        restore(snapshot)
    }

    private func restore(_ snapshot: ImageDocument) {
        document = snapshot
        if let old = selection {
            let kept = old.intersection(snapshot.canvas)
            selection = kept.isEmpty ? nil : kept
        }
        if shape(selectedID) == nil { selectedID = nil }
        styleCheckpoint = nil
        if tool == .crop { tool = .select }
        updateUndoState()
    }

    private func updateUndoState() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    // MARK: Result

    /// True while Save encodes the image, the button waits then.
    @Published private(set) var saving = false

    /// The file Save writes: shapes painted in, cropped, scaled and encoded. Encoding a large
    /// image takes a moment, so it runs off the main thread and `done` gets the result (nil
    /// when the image could not be encoded) on the main thread. The image is taken as it is
    /// at the call; a second call while the first one runs is ignored.
    func export(_ done: @escaping (ClipContent?) -> Void) {
        guard !saving else { return }
        saving = true
        let document = document, layer = layer, size = outputSize
        let format = format, quality = quality / 100
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = Self.render(document, layer, size: size, format: format, quality: quality)
            DispatchQueue.main.async {
                self?.saving = false
                done(data.map {
                    ClipContent(mime: format.mime, data: $0, width: size.width, height: size.height)
                })
            }
        }
    }

    nonisolated private static func render(
        _ document: ImageDocument, _ layer: FloatingLayer?, size: (width: Int, height: Int),
        format: ImageFormat, quality: Double
    ) -> Data? {
        var document = document
        // Not placed yet, but the user sees it in the image.
        if let layer { document.embed(layer) }
        guard let flat = document.flatten(),
              let scaled = ImageCodec.scaled(flat, width: size.width, height: size.height) else { return nil }
        return ImageCodec.encode(scaled, as: format, quality: quality)
    }

    /// Encodes in the background a moment after the last change, to show the size of the result.
    private func scheduleEncode() {
        generation += 1
        let generation = generation, document = document, layer = layer, area = visible
        let size = outputSize, format = format, quality = quality / 100
        encoder.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            // A newer change is already waiting, this one would be thrown away.
            guard DispatchQueue.main.sync(execute: { self?.generation == generation }) else { return }
            let data = Self.render(document, layer, size: size, format: format, quality: quality)
            let result = Unchecked(value: data.map {
                Encoded(
                    bytes: $0.count, width: size.width, height: size.height, image: ImageCodec.decode($0),
                    area: area)
            })
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.encoded = result.value
            }
        }
    }
}
