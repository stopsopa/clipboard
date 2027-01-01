import SwiftUI

/// The tools of the editor: a row of icons, and the key of each one in the same column below.
/// Looks like a segmented picker, but is not one, because that has no place for a second row.
struct ToolPicker: View {
    @Binding var tool: EditorTool
    @State private var hovered: EditorTool?

    private static let rowHeight: CGFloat = 26

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(EditorTool.allCases) { column($0) }
        }
        .background(alignment: .top) {
            RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.08)).frame(height: Self.rowHeight)
        }
        .fixedSize()
        // The rest of the toolbar lines up with the icons, not with the middle of both rows.
        .alignmentGuide(VerticalAlignment.center) { _ in Self.rowHeight / 2 }
    }

    private func column(_ item: EditorTool) -> some View {
        let isSelected = tool == item
        return Button { tool = item } label: {
            VStack(spacing: 2) {
                Image(systemName: item.symbol)
                    .font(.system(size: 13))
                    .frame(width: 32, height: Self.rowHeight)
                    .background(
                        .primary.opacity(isSelected ? 0.25 : hovered == item ? 0.1 : 0),
                        in: RoundedRectangle(cornerRadius: 6))
                Text(item.key.uppercased())
                    .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = item } else if hovered == item { hovered = nil }
        }
        .help(item.label)
        .accessibilityLabel(item.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
