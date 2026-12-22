import AppKit
import ClipboardCore

/// Row sizes and text, shared by drawing and height calculation.
struct RowLayout {
    static let font = NSFont.systemFont(ofSize: 13)
    static let lineHeight: CGFloat = 17
    static let padding: CGFloat = 8
    /// Space between the window edge and the selection frame, the same on both sides.
    static let margin: CGFloat = 8

    let lines: Int
    let maxThumbnail: CGSize

    init(config: Config) {
        lines = max(1, config.previewLines)
        maxThumbnail = CGSize(width: max(16, config.thumbnailWidth), height: max(16, config.thumbnailHeight))
    }

    /// The first lines of the text, without empty lines at the start.
    func previewLines(_ item: ItemSummary) -> [String] {
        let all = (item.textStart ?? "").split(
            maxSplits: 400, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var shown = all.drop { $0.allSatisfy(\.isWhitespace) }.prefix(lines).map {
            $0.prefix(500).replacingOccurrences(of: "\t", with: "    ")
        }
        while shown.last?.allSatisfy(\.isWhitespace) == true { shown.removeLast() }
        return shown.isEmpty ? ["(only whitespace)"] : shown
    }

    /// Fits the image into the configured limits. Small images are not enlarged.
    func thumbnailSize(_ item: ItemSummary) -> CGSize {
        let width = CGFloat(max(1, item.width ?? 1)), height = CGFloat(max(1, item.height ?? 1))
        let scale = min(1, maxThumbnail.width / width, maxThumbnail.height / height)
        return CGSize(width: max(1, width * scale), height: max(1, height * scale))
    }

    func height(_ item: ItemSummary) -> CGFloat {
        let content = item.isImage
            ? max(Self.lineHeight, thumbnailSize(item).height)
            : CGFloat(previewLines(item).count) * Self.lineHeight
        return content.rounded(.up) + 2 * Self.padding
    }
}

/// Loads thumbnails in the background and keeps recent ones in memory.
@MainActor final class ThumbnailLoader {
    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "clipboard.thumbnails", qos: .userInitiated)

    init() { cache.countLimit = 300 }

    func clear() { cache.removeAllObjects() }

    func load(_ item: ItemSummary, size: CGSize, store: ItemStore, done: @escaping (NSImage) -> Void) {
        let key = "\(item.id)-\(item.createdAt)-\(Int(size.width))x\(Int(size.height))"
        if let image = cache.object(forKey: key as NSString) { return done(image) }
        let id = item.id
        queue.async {
            let image = (try? store.content(id: id)).flatMap { $0 }.flatMap { content in
                Self.thumbnail(content.data, maxPixels: max(size.width, size.height) * 2)
            }
            DispatchQueue.main.async {
                guard let image else { return }
                self.cache.setObject(image, forKey: key as NSString)
                done(image)
            }
        }
    }

    nonisolated private static func thumbnail(_ data: Data, maxPixels: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixels,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

/// Draws one history item. Every line is cut at the edge, so the row height is predictable.
final class ItemCell: NSView {
    /// Versions of an image are moved to the right under it.
    private static let versionIndent: CGFloat = 28

    private var item: ItemSummary?
    private var rowLayout: RowLayout?
    private var thumbnail: NSImage?
    private let versionsButton = VersionsButton()
    private let deleteButton = DeleteButton()

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(versionsButton)
        addSubview(deleteButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layout() {
        super.layout()
        versionsButton.place(in: bounds)
        deleteButton.place(in: bounds)
    }

    func configure(
        _ item: ItemSummary, layout: RowLayout, store: ItemStore, loader: ThumbnailLoader,
        expanded: Bool, onToggleVersions: @escaping () -> Void, onDelete: @escaping () -> Void
    ) {
        versionsButton.configure(count: item.versionCount, expanded: expanded)
        versionsButton.onToggle = onToggleVersions
        deleteButton.reset()
        deleteButton.question = item.versionCount == 0 ? "Delete?" : "Delete with \(item.versionCount) versions?"
        deleteButton.onDelete = onDelete
        self.item = item
        rowLayout = layout
        thumbnail = nil
        toolTip = item.transformError.map { "Saved without transformation.\n\($0)" }
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(
            item.isImage ? "Image, \(Self.info(item))" : layout.previewLines(item).joined(separator: "\n"))
        if item.isImage {
            loader.load(item, size: layout.thumbnailSize(item), store: store) { [weak self] image in
                guard self?.item?.id == item.id else { return }
                self?.thumbnail = image
                self?.needsDisplay = true
            }
        }
        needsDisplay = true
    }

    /// Format, resolution and file size of an image, e.g. "AVIF   2222 × 1740   43 KB".
    static func info(_ item: ItemSummary) -> String {
        let format = item.mime.split(separator: "/").last.map { $0.uppercased() } ?? ""
        let size = ByteCountFormatter.string(fromByteCount: Int64(item.byteSize), countStyle: .file)
        return "\(format)   \(item.width ?? 0) × \(item.height ?? 0)   \(size)"
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item, let layout = rowLayout else { return }
        let warningWidth: CGFloat = item.transformError == nil ? 0 : 22
        let indent = item.parentID == nil ? 0 : Self.versionIndent
        var area = bounds.insetBy(dx: RowLayout.margin + 8, dy: RowLayout.padding)
        area.origin.x += indent
        area.size.width -= indent + DeleteButton.idleWidth + 4

        if warningWidth > 0, let icon = NSImage(
            systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Script failed")?
            .withSymbolConfiguration(.init(paletteColors: [.systemOrange])) {
            icon.draw(in: NSRect(x: area.maxX - 16, y: bounds.midY - 7, width: 16, height: 14))
        }

        if item.isImage {
            let size = layout.thumbnailSize(item)
            let frame = NSRect(x: area.minX, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
            if let thumbnail {
                thumbnail.draw(
                    in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                    hints: [.interpolation: NSImageInterpolation.high.rawValue])
            } else {
                NSColor.quaternaryLabelColor.setFill()
                frame.fill()
            }

            let info = NSAttributedString(string: Self.info(item), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: Palette.icon,
            ])
            let infoSize = info.size()
            let right = area.maxX - warningWidth - (item.versionCount > 0 ? VersionsButton.width + 6 : 0)
            // Left out when the window is too narrow to show it next to the picture.
            if right - infoSize.width > frame.maxX + 12 {
                info.draw(at: NSPoint(x: right - infoSize.width, y: bounds.midY - infoSize.height / 2))
            }
            return
        }

        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        for (index, line) in layout.previewLines(item).enumerated() {
            let frame = NSRect(
                x: area.minX, y: area.minY + CGFloat(index) * RowLayout.lineHeight,
                width: area.width - warningWidth, height: RowLayout.lineHeight)
            (line as NSString).draw(in: frame, withAttributes: [
                .font: RowLayout.font, .foregroundColor: Palette.text, .paragraphStyle: style,
            ])
        }
    }
}

final class ItemRowView: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {
        // Flipped view: the bottom edge has the largest y.
        Palette.separatorTop.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 0.5).fill(using: .sourceOver)
        Palette.separatorBottom.setFill()
        NSRect(x: 0, y: bounds.maxY - 0.5, width: bounds.width, height: 0.5).fill(using: .sourceOver)
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: RowLayout.margin, dy: 1.5), xRadius: 6, yRadius: 6)
        Palette.selectionFill.setFill()
        path.fill()
        Palette.selectionFrame.setStroke()
        path.lineWidth = 1.5
        path.stroke()
    }

    override var isSelected: Bool { didSet { needsDisplay = true } }
    /// Keeps the text colour unchanged in the selected row.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}
