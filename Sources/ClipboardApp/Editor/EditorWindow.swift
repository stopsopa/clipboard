import AppKit
import ClipboardCore
import SwiftUI

/// The image editor: opened from an image in the history, saves the result as a version of
/// that image. Unlike the popup it is a normal window which activates the app, because the
/// text tool needs the keyboard and the window has to stay open next to other apps.
/// Esc closes the editor also when the keyboard is in a slider or a button and not in the
/// canvas, which handles Esc itself. Closing asks first when there are changes.
private final class EscClosingWindow: NSWindow {
    /// The canvas decides: with a selection Esc only drops that.
    var onEscape: (() -> Void)?
    override func cancelOperation(_ sender: Any?) {
        if let onEscape { onEscape() } else { performClose(nil) }
    }
}

@MainActor final class EditorWindowController: NSObject, NSWindowDelegate {
    let itemID: Int64
    let window: NSWindow
    let model: EditorModel
    let canvas: CanvasView

    private let store: ItemStore
    /// Versions are one level deep: editing a version saves a sibling of it.
    private let parent: Int64
    private let onSaved: (_ version: Int64, _ parent: Int64) -> Void
    private let onClose: (EditorWindowController) -> Void
    private var saved = false
    /// Key of the remembered window frame in the settings. Saved by hand and not with
    /// `setFrameAutosaveName`, which works for one window per name, and several editors may be open.
    private static let frameName = "ImageEditor"

    /// Nil when the item is not an image which can be decoded. `compare` is the place of the
    /// comparison bar, `onCompare` gets it when the user moves the bar.
    init?(
        item: ItemSummary, store: ItemStore, compare: Double, onCompare: @escaping (Double) -> Void,
        onSaved: @escaping (_ version: Int64, _ parent: Int64) -> Void,
        onClose: @escaping (EditorWindowController) -> Void
    ) {
        guard let content = try? store.content(id: item.id), !content.isText,
              let image = ImageCodec.decode(content.data) else { return nil }
        itemID = item.id
        parent = item.parentID ?? item.id
        self.store = store
        self.onSaved = onSaved
        self.onClose = onClose
        model = EditorModel(image: image, originalBytes: content.data.count, compare: compare)
        model.onCompareChanged = onCompare
        canvas = CanvasView(model: model)

        // Sized for the image at half its pixels (the usual retina screenshot), within the screen.
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let size = CGSize(
            width: min(max(CGFloat(image.width) / 2 + 60, 1080), screen.width * 0.85),
            height: min(max(CGFloat(image.height) / 2 + 270, 620), screen.height * 0.85))
        let window = EscClosingWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        self.window = window
        window.onEscape = { [weak canvas] in canvas?.escape() }
        window.title = "Edit Image"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: EditorView(model: model, canvas: canvas))
        window.setContentSize(size)
        window.center()
        // The size and place the user gave the editor last time win over the ones above.
        window.setFrameUsingName(Self.frameName)
        super.init()
        window.delegate = self
        model.onSave = { [weak self] in self?.save() }
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    // The keyboard may be in a slider or a button. The window asks its delegate then, and the
    // commands still reach the canvas.
    @objc func paste(_ sender: Any?) { canvas.paste(sender) }
    @objc func selectAll(_ sender: Any?) { canvas.selectAll(sender) }

    private func save() {
        // Ends the editing of a text, so that it is part of the saved image.
        window.makeFirstResponder(canvas)
        model.error = nil
        model.export { [weak self] content in
            // The window was closed while the image was encoded: the user gave it up.
            guard let self, window.isVisible else { return }
            guard let content else {
                model.error = "The image could not be encoded."
                return
            }
            do {
                let version = try store.addVersion(content, parent: parent)
                saved = true
                window.close()
                onSaved(version, parent)
            } catch {
                model.error = error.localizedDescription
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.hasChanges && !saved else { return true }
        let alert = NSAlert()
        alert.messageText = "Close without saving?"
        alert.informativeText = "The changes exist only in this window."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func windowDidEndLiveResize(_ notification: Notification) { window.saveFrame(usingName: Self.frameName) }
    func windowDidMove(_ notification: Notification) { window.saveFrame(usingName: Self.frameName) }

    func windowWillClose(_ notification: Notification) {
        window.saveFrame(usingName: Self.frameName)
        onClose(self)
    }
}

private struct CanvasHost: NSViewRepresentable {
    let canvas: CanvasView

    func makeNSView(context: Context) -> CanvasView { canvas }
    func updateNSView(_ view: CanvasView, context: Context) {}
}

struct EditorView: View {
    @ObservedObject var model: EditorModel
    let canvas: CanvasView
    @State private var showsHelp = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar.padding(.horizontal, 10).padding(.vertical, 8)
            Divider()
            // Always the same height, so the image doesn't jump when the tool changes.
            EditorOptions(model: model).padding(.horizontal, 10).frame(height: 36)
            Divider()
            CanvasHost(canvas: canvas)
            Divider()
            hints.padding(.horizontal, 10).frame(height: 26)
            Divider()
            export.padding(10)
        }
        .frame(minWidth: 1060, minHeight: 540)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("Tool", selection: $model.tool) {
                ForEach(EditorTool.allCases) { tool in
                    Image(systemName: tool.symbol).help(tool.label).accessibilityLabel(tool.label).tag(tool)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            ColorPicker("Colour", selection: color, supportsOpacity: false).labelsHidden()
            // Icons instead of words: the toolbar has to fit into a narrow window.
            Image(systemName: "lineweight").help("Thickness of lines").accessibilityLabel("Thickness")
            Slider(value: $model.lineWidth, in: 1...max(40, model.full.width / 40))
                .frame(width: 80)
                .help("Thickness of lines")
            Image(systemName: "textformat.size").help("Size of text, badges and stamps")
                .accessibilityLabel("Text size")
            Slider(value: $model.fontSize, in: 8...max(120, model.full.width / 8))
                .frame(width: 80)
                .help("Size of text, badges and stamps")

            Spacer(minLength: 0)
            turnButton("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip horizontally", .flipHorizontal)
            turnButton("arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip vertically", .flipVertical)
            turnButton("rotate.left", "Rotate left by 90°", .counterclockwise)
            turnButton("rotate.right", "Rotate right by 90°", .clockwise)
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!model.canUndo && model.layer == nil)
                .keyboardShortcut("z", modifiers: .command)
                .help("Undo")
            Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!model.canRedo || model.layer != nil)
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .help("Redo")
        }
        .lineLimit(1)
    }

    private func turnButton(_ symbol: String, _ label: String, _ turn: ImageTurn) -> some View {
        Button { model.turn(turn) } label: { Image(systemName: symbol) }
            .help("\(label): the selected area, or the whole image")
            .accessibilityLabel(label)
    }

    /// What the mouse and the modifiers do right now, and a button with all of it.
    private var hints: some View {
        HStack(spacing: 14) {
            ForEach(EditorHelp.hints(model), id: \.keys) { hint in
                HStack(spacing: 4) {
                    Text(hint.keys).fontWeight(.semibold)
                    Text(hint.action).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button { showsHelp.toggle() } label: { Label("Shortcuts", systemImage: "questionmark.circle") }
                .buttonStyle(.borderless)
                .popover(isPresented: $showsHelp) { EditorHelp() }
        }
        .font(.caption)
        .lineLimit(1)
    }

    private var export: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("Format", selection: $model.format) {
                    ForEach(ImageFormat.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .fixedSize()
                Text("Quality").padding(.leading, 8)
                Slider(value: $model.quality, in: 5...99, step: 1)
                    .frame(minWidth: 60, maxWidth: 200)
                    .disabled(!model.format.hasQuality)
                Text("\(Int(model.quality))").monospacedDigit().frame(width: 24, alignment: .trailing)
                Text("Size").padding(.leading, 8)
                Slider(value: $model.scale, in: model.minScale...100)
                    .frame(minWidth: 60, maxWidth: 200)
                Text(model.scale < 10 ? String(format: "%.1f %%", model.scale) : "\(Int(model.scale)) %")
                    .monospacedDigit().frame(width: 44, alignment: .trailing)
                Text(dimensions).monospacedDigit().foregroundStyle(.secondary).fixedSize()
            }
            HStack {
                Text(result).monospacedDigit()
                if !model.format.hasTransparency {
                    Text("JPEG has no transparency, it becomes white.").foregroundStyle(.secondary)
                }
                if let error = model.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
                Spacer()
                if model.saving { ProgressView().controlSize(.small) }
                Button("Save as Version") { model.onSave?() }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.saving)
                    .help("Adds the result to the history, under the image it was made from (⌘S)")
            }
        }
        .lineLimit(1)
    }

    private var color: Binding<Color> {
        Binding {
            Color(.sRGB, red: model.color.red, green: model.color.green, blue: model.color.blue)
        } set: { new in
            guard let color = NSColor(new).usingColorSpace(.sRGB) else { return }
            model.color = RGBA(
                red: color.redComponent, green: color.greenComponent, blue: color.blueComponent)
        }
    }

    private var dimensions: String {
        let before = model.visible, after = model.outputSize
        return "\(Int(before.width)) × \(Int(before.height)) → \(after.width) × \(after.height)"
    }

    private var result: String {
        let original = Self.size(Int64(model.originalBytes))
        guard let encoded = model.encoded else { return "Result: …  (original \(original))" }
        let size = Self.size(Int64(encoded.bytes))
        return "Result: \(size)  (original \(original))"
    }

    // "18 KB / 18,432 B": the rounded unit for a glance, the exact bytes for comparing close results.
    private static func size(_ bytes: Int64) -> String {
        let human = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        return "\(human) / \(bytes.formatted(.number.grouping(.automatic))) B"
    }
}
