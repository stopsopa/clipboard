import ClipboardCore
import SwiftUI

enum EditorTool: String, CaseIterable, Identifiable {
    case select, line, arrow, rectangle, oval, text, crop

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .oval: "circle"
        case .text: "textformat"
        case .crop: "crop"
        }
    }

    var label: String {
        switch self {
        case .select: "Select and move"
        case .line: "Line (Shift: straight)"
        case .arrow: "Arrow (Shift: straight)"
        case .rectangle: "Rectangle (Shift: square)"
        case .oval: "Oval (Shift: circle)"
        case .text: "Text"
        case .crop: "Crop (keeps the ratio, Shift frees it)"
        }
    }
}

/// Lets a value which is safe to read from any thread cross into a background closure.
struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
}

/// Everything the image editor changes. Nothing reaches the database before `export`:
/// shapes stay separate objects and the crop is only a frame, both in pixels of the original.
@MainActor final class EditorModel: ObservableObject {
    struct Encoded {
        let bytes: Int
        let width: Int
        let height: Int
        let image: CGImage?
    }

    private struct Snapshot {
        var shapes: [Annotation]
        var crop: CGRect?
    }

    let image: CGImage
    let originalBytes: Int
    let full: CGRect
    var onSave: (() -> Void)?

    @Published var shapes: [Annotation] = [] { didSet { scheduleEncode() } }
    @Published var crop: CGRect? { didSet { scheduleEncode() } }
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

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private var styleCheckpoint: UUID?
    private var loadingStyle = false
    private var generation = 0
    private let encoder = DispatchQueue(label: "clipboard.editor.encode", qos: .userInitiated)

    init(image: CGImage, originalBytes: Int, compare: Double = 0.9) {
        self.image = image
        self.originalBytes = originalBytes
        self.compare = min(max(compare, 0), 1)
        full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // Screenshots of retina screens are large, a fixed thickness would be a hairline on them.
        let side = CGFloat(max(image.width, image.height))
        lineWidth = max(2, (side / 300).rounded())
        fontSize = max(14, (side / 35).rounded())
        scheduleEncode()
    }

    /// The part of the image which is kept.
    var visible: CGRect { crop ?? full }
    var hasChanges: Bool { !undoStack.isEmpty }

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
        color = shape.color
        lineWidth = shape.lineWidth
        fontSize = shape.fontSize
        loadingStyle = false
    }

    func deleteSelected() {
        guard let selectedID else { return }
        checkpoint()
        remove(selectedID)
    }

    /// The toolbar changes the selected shape, and the style of the next ones.
    private func applyStyle() {
        guard !loadingStyle, let selectedID, var changed = shape(selectedID) else { return }
        changed.color = color
        changed.lineWidth = lineWidth
        changed.fontSize = fontSize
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
        pendingCrop = tool == .crop ? visible : nil
        if tool == .crop { selectedID = nil }
    }

    func applyCrop() {
        if let pendingCrop {
            let frame = pendingCrop.integral.intersection(visible)
            if frame != visible && frame.width >= 1 && frame.height >= 1 {
                checkpoint()
                crop = frame
            }
        }
        tool = .select
    }

    // MARK: Undo

    /// Call before a change, to make it undoable.
    func checkpoint() {
        undoStack.append(Snapshot(shapes: shapes, crop: crop))
        redoStack = []
        styleCheckpoint = nil
        updateUndoState()
    }

    func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        redoStack.append(Snapshot(shapes: shapes, crop: crop))
        restore(snapshot)
    }

    func redo() {
        guard let snapshot = redoStack.popLast() else { return }
        undoStack.append(Snapshot(shapes: shapes, crop: crop))
        restore(snapshot)
    }

    private func restore(_ snapshot: Snapshot) {
        shapes = snapshot.shapes
        crop = snapshot.crop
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
        let source = Unchecked(value: image), size = outputSize
        let shapes = shapes, crop = crop, format = format, quality = quality / 100
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = Self.render(
                source.value, shapes: shapes, crop: crop, size: size, format: format, quality: quality)
            DispatchQueue.main.async {
                self?.saving = false
                done(data.map {
                    ClipContent(mime: format.mime, data: $0, width: size.width, height: size.height)
                })
            }
        }
    }

    nonisolated private static func render(
        _ image: CGImage, shapes: [Annotation], crop: CGRect?, size: (width: Int, height: Int),
        format: ImageFormat, quality: Double
    ) -> Data? {
        guard let flat = ShapeRenderer.flatten(image, shapes: shapes, crop: crop),
              let scaled = ImageCodec.scaled(flat, width: size.width, height: size.height) else { return nil }
        return ImageCodec.encode(scaled, as: format, quality: quality)
    }

    /// Encodes in the background a moment after the last change, to show the size of the result.
    private func scheduleEncode() {
        generation += 1
        let generation = generation, source = Unchecked(value: image)
        let shapes = shapes, crop = crop, size = outputSize, format = format, quality = quality / 100
        encoder.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            // A newer change is already waiting, this one would be thrown away.
            guard DispatchQueue.main.sync(execute: { self?.generation == generation }) else { return }
            let data = Self.render(
                source.value, shapes: shapes, crop: crop, size: size, format: format, quality: quality)
            let result = Unchecked(value: data.map {
                Encoded(bytes: $0.count, width: size.width, height: size.height, image: ImageCodec.decode($0))
            })
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.encoded = result.value
            }
        }
    }
}
