import ClipboardCore
import SwiftUI

/*
 The second row of the editor: settings of the tool, of the selected shape or of the selected
 area, whichever is in use. And the texts about the mouse and the keyboard: the line under the
 image shows only what works at the moment, the popover of its button everything.
 */

struct EditorOptions: View {
    @ObservedObject var model: EditorModel

    private enum Content {
        case area, crop, highlighter, redact, badge, stamp, spotlight, eraser, other
    }

    /// The selected shape goes before the tool: the controls change it.
    private var content: Content {
        if model.layer != nil || model.selection != nil { return .area }
        switch model.shape(model.selectedID)?.kind {
        case .highlighter: return .highlighter
        case .redact: return .redact
        case .badge: return .badge
        case .stamp: return .stamp
        case .spotlight: return .spotlight
        case .none: break
        default: return .other
        }
        return switch model.tool {
        case .highlighter: .highlighter
        case .redact: .redact
        case .badge: .badge
        case .stamp: .stamp
        case .spotlight: .spotlight
        case .eraser: .eraser
        case .crop: .crop
        default: .other
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            switch content {
            case .area: area
            case .crop:
                Button("Apply") { model.applyCrop() }
                    .help("Enter applies, Esc cancels, Shift frees the ratio")
                Button("Cancel") { model.tool = .select }
            case .highlighter:
                ForEach(RGBA.highlighters, id: \.name) { pen in swatch(pen.name, pen.color) }
                thickness
            case .redact: redact
            case .badge: badge
            case .stamp:
                Picker("Stamp", selection: $model.options.stamp) {
                    Image(systemName: "checkmark").accessibilityLabel("Check").tag(Annotation.Stamp.check)
                    Image(systemName: "xmark").accessibilityLabel("Cross").tag(Annotation.Stamp.cross)
                    Image(systemName: "exclamationmark").accessibilityLabel("Exclamation mark")
                        .tag(Annotation.Stamp.exclamation)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            case .spotlight: spotlight
            case .eraser:
                thickness
                Text("Erases to transparent, shapes too.").foregroundStyle(.secondary)
            case .other:
                if model.selectedID == nil {
                    Text("⌘V pastes another image onto this one").foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if model.selectedID != nil {
                Button("Rasterize") { model.rasterizeSelected() }
                    .help("Paints the shape into the image, it can't be moved any more")
                Button("Delete") { model.deleteSelected() }.help("⌫")
            }
        }
        .lineLimit(1)
        .controlSize(.small)
    }

    @ViewBuilder private var area: some View {
        slider("Blur", $model.areaBlur, 0...100, unit: "%")
        if model.layer == nil {
            Button("Crop Image to Selection") { model.cropToSelection() }
            Button("Erase") { model.deleteSelected() }.help("Makes the area transparent (⌫)")
            Button("Deselect") { model.selection = nil }.help("Esc")
        } else {
            Button("Place") { model.placeLayer() }
                .keyboardShortcut(.defaultAction)
                .help("Paints it into the image (Enter)")
            Button("Cancel") { model.cancelLayer() }.help("Esc")
        }
    }

    @ViewBuilder private var redact: some View {
        Picker("Effect", selection: $model.options.redaction) {
            Text("Pixelate").tag(Annotation.Redaction.pixelate)
            Text("Blur").tag(Annotation.Redaction.blur)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .help("Pixelate is safer for text: a soft blur can be read back")
        if model.selectedID == nil || model.tool == .redact {
            Picker("Shape", selection: $model.options.redactBrush) {
                Image(systemName: "rectangle").accessibilityLabel("Rectangle").tag(false)
                Image(systemName: "paintbrush.pointed").accessibilityLabel("Brush").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .help("Rectangle or brush, for the next one")
        }
        slider("Strength", pixels(\.redactAmount), 4...Double(model.maxAmount), unit: "px")
        if model.options.redactBrush { thickness }
    }

    @ViewBuilder private var badge: some View {
        if let number = model.selectedBadge {
            Stepper("Number \(number)", value: Binding { number } set: { model.setSelectedBadge($0) }, in: 0...999)
        } else {
            Text("Next number: \(model.nextBadge)").foregroundStyle(.secondary)
        }
        Button("Renumber All") { model.renumberBadges() }.help("Closes gaps: 1, 2, 3...")
    }

    @ViewBuilder private var spotlight: some View {
        Picker("Shape", selection: $model.options.ellipse) {
            Image(systemName: "rectangle").accessibilityLabel("Rectangle").tag(false)
            Image(systemName: "circle").accessibilityLabel("Ellipse").tag(true)
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        slider("Gradient", percent(\.gradient), 0...100, unit: "%")
            .help("0: full effect right at the border, 100: it grows up to the farthest corner")
        slider("Blur", pixels(\.spotlightBlur), 0...Double(model.maxAmount), unit: "px")
        slider("Dim", percent(\.dim), 0...100, unit: "%")
        Toggle("Border", isOn: $model.options.spotlightBorder)
    }

    private var thickness: some View {
        slider("Thickness", pixels(\.brushWidth), 4...Double(max(120, model.full.width / 8)), unit: "px")
    }

    private func slider(
        _ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, unit: String
    ) -> some View {
        HStack(spacing: 6) {
            Text(label).fixedSize()
            Slider(value: value, in: range).frame(width: 110).accessibilityLabel(label)
            Text("\(Int(value.wrappedValue.rounded())) \(unit)").monospacedDigit().frame(width: 44, alignment: .leading)
        }
    }

    private func pixels(_ path: WritableKeyPath<ToolOptions, CGFloat>) -> Binding<Double> {
        Binding { Double(model.options[keyPath: path]) } set: { model.options[keyPath: path] = CGFloat($0) }
    }

    private func percent(_ path: WritableKeyPath<ToolOptions, CGFloat>) -> Binding<Double> {
        Binding { Double(model.options[keyPath: path] * 100) } set: { model.options[keyPath: path] = CGFloat($0) / 100 }
    }

    private func swatch(_ name: String, _ color: RGBA) -> some View {
        Button { model.options.highlight = color } label: {
            Circle()
                .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue))
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(.primary, lineWidth: model.options.highlight == color ? 2 : 0))
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }
}

/// All shortcuts of the editor, and the choice of them for the line under the image.
struct EditorHelp: View {
    struct Hint {
        let keys: String
        let action: String

        init(_ keys: String, _ action: String) {
            self.keys = keys
            self.action = action
        }
    }

    @MainActor static func hints(_ model: EditorModel) -> [Hint] {
        if model.layer != nil {
            return [
                Hint("Drag", "move, handles resize"), Hint("⇧", "one direction / corner: free ratio"),
                Hint("⌃", "clip"), Hint("⌥ handle", "rotate (⇧ 15°)"), Hint("⌘", "no snapping"),
                Hint("⌘Z", "one step back"), Hint("Enter", "place"), Hint("Esc", "cancel"),
            ]
        }
        if model.selection != nil {
            return [
                Hint("Drag", "move pixels, handles resize"), Hint("⇧", "one direction / corner: free ratio"),
                Hint("⌃", "only the border"), Hint("⌥", "inside: copy, handle: rotate"),
                Hint("⌫", "erase"), Hint("Esc", "deselect"),
            ]
        }
        if model.tool == .select, let shape = model.shape(model.selectedID), shape.hasHandles {
            return [Hint("Drag", "move"), Hint("Handles", "resize"), Hint("⇧", "keep ratio / one direction")]
                + (shape.isRotatable ? [Hint("Knob, ⌥ handle", "rotate (⇧ 15°)")] : [])
                + [Hint("⌘", "no snapping"), Hint("⌫", "delete")]
        }
        if model.tool == .select, model.shape(model.selectedID)?.text != nil {
            return [
                Hint("Drag", "move"), Hint("Handles", "change the box, the text wraps in it"),
                Hint("Double click", "edit"), Hint("⌫", "delete"),
            ]
        }
        switch model.tool {
        case .select:
            return [
                Hint("Drag", "move a shape, over the edge enlarges the image"), Hint("⇧", "one direction"),
                Hint("⌘", "no snapping"), Hint("⌫", "delete"), Hint("⌘V", "paste an image"),
            ]
        case .area: return [Hint("Drag", "select an area"), Hint("⇧", "square"), Hint("⌘A", "select all")]
        case .line, .arrow: return [Hint("⇧", "steps of 45°")]
        case .rectangle, .oval, .spotlight: return [Hint("⇧", "equal sides")]
        case .highlighter, .eraser: return [Hint("⇧", "straight line")]
        case .redact:
            return [Hint("⇧", model.options.redactBrush ? "straight line" : "equal sides")]
        case .badge, .stamp: return [Hint("Click", "add one, keep the button down to place it")]
        case .text:
            return [
                Hint("Click", "write"), Hint("Drag", "draw a box"), Hint("Handles", "change the box while writing"),
                Hint("⌥ Enter", "new line"), Hint("Enter", "done"),
            ]
        case .crop: return [Hint("⇧", "free the ratio"), Hint("Enter", "apply"), Hint("Esc", "cancel")]
        }
    }

    private static let sections: [(title: String, hints: [Hint])] = [
        ("Pasted image and selected area", [
            Hint("drag inside", "move the pixels"),
            Hint("drag a corner", "resize, keeps the ratio, ⇧ frees it"),
            Hint("drag a side", "stretch"),
            Hint("⇧ drag inside", "move in one direction"),
            Hint("⌃ drag a handle", "pasted: clip. Selected area: change only the border"),
            Hint("⌃ drag inside", "move only the border over the pixels"),
            Hint("⌥ drag a handle, or the knob", "rotate, with ⇧ in steps of 15°"),
            Hint("⌥ drag inside", "selected area: move a copy"),
            Hint("⌘ while dragging", "no snapping"),
            Hint("arrows, ⇧ arrows", "move by 1 or 10 pixels"),
            Hint("Enter", "place it into the image"),
            Hint("⌫", "erase the area, or drop the pasted image"),
        ]),
        ("Window", [
            Hint("⌘V", "paste an image onto this one"),
            Hint("⌘A, ⌃A", "select all"),
            Hint("Esc", "drop the selection, then close the window"),
            Hint("⌘Z, ⇧⌘Z", "undo, redo, also the steps before an image is placed"),
            Hint("⌘S", "save as version"),
            Hint("pinch, ⌘ scroll, ⌘+ ⌘−", "zoom"),
            Hint("⌘0", "fit into the window"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.sections, id: \.title) { section in table(section.title, section.hints) }
            table("Tools", [
                Hint(EditorTool.allCases.map { $0.key.uppercased() }.joined(separator: " "), "in the order of the toolbar"),
            ])
        }
        .padding(16)
        .fixedSize()
    }

    private func table(_ title: String, _ hints: [Hint]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                ForEach(hints, id: \.keys) { hint in
                    GridRow {
                        Text(hint.keys).fontWeight(.medium)
                        Text(hint.action).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
