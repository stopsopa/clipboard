import AppKit

/// Turns Markdown into styled text for the preview of a text item.
///
/// No library is used: Foundation parses GitHub flavoured Markdown itself
/// (`AttributedString(markdown:)`: headings, lists, quotes, code blocks, tables, strikethrough,
/// links). It only marks what every piece of text is, without giving it a look or even line
/// breaks between blocks. This type adds those: fonts, indents, bullets and numbers, columns.
public enum MarkdownRenderer {
    /// Longer texts are cut before parsing, to keep the preview quick.
    public static let maxLength = 300_000

    public static func render(_ source: String, fontSize: CGFloat = 14) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: true, interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible)
        // Cut once, also for the plain text which is shown when the parser gives up.
        let source = String(source.prefix(maxLength))
        guard let parsed = try? AttributedString(markdown: source, options: options)
        else {
            return NSAttributedString(string: source, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor.labelColor,
            ])
        }

        let output = NSMutableAttributedString()
        var lastBlock: Int?, lastListItem: Int?, lastRow: Int?, afterCode = false
        for run in parsed.runs {
            let components = run.presentationIntent?.components ?? []
            let block = Block(components, fontSize: fontSize)
            var text = String(parsed[run.range].characters)

            if components.first?.identity != lastBlock {
                if output.length > 0 {
                    // Cells of one table row stand next to each other, everything else below.
                    let sameRow = block.row != nil && block.row == lastRow
                    output.append(NSAttributedString(string: sameRow ? "\t" : "\n", attributes: block.attributes))
                }
                // Only the first paragraph of a list item gets the bullet or the number.
                if let marker = block.marker, block.listItem != lastListItem {
                    output.append(NSAttributedString(string: marker + "\t", attributes: block.attributes))
                } else if block.listItem != nil {
                    block.paragraph.firstLineHeadIndent = block.paragraph.headIndent
                }
                // The lines of a code block stand close together, so the gap after the block
                // has to come from what follows it.
                if afterCode { block.paragraph.paragraphSpacingBefore += fontSize * 0.6 }
                afterCode = block.isCode
                lastBlock = components.first?.identity
                lastListItem = block.listItem
                lastRow = block.row
            }

            if block.isRule {
                text = String(repeating: "─", count: 40)
            } else if block.isCode, text.hasSuffix("\n") {
                text.removeLast()
            }
            var attributes = block.attributes
            style(&attributes, inline: run.inlinePresentationIntent, link: run.link, fontSize: fontSize)
            output.append(NSAttributedString(string: text, attributes: attributes))
        }
        return output
    }

    private static func style(
        _ attributes: inout [NSAttributedString.Key: Any], inline: InlinePresentationIntent?, link: URL?,
        fontSize: CGFloat
    ) {
        var font = attributes[.font] as? NSFont ?? .systemFont(ofSize: fontSize)
        if let inline {
            if inline.contains(.code) {
                font = .monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
                attributes[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.1)
            }
            if inline.contains(.stronglyEmphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            }
            if inline.contains(.emphasized) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
            if inline.contains(.strikethrough) {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
        }
        attributes[.font] = font
        if let link {
            attributes[.link] = link
            attributes[.foregroundColor] = NSColor.linkColor
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
    }

    /// What a block of the document is, read from the marks of Foundation, and its look.
    private final class Block {
        private(set) var isCode = false
        private(set) var isRule = false
        /// Identity of the list item, the table row.
        private(set) var listItem: Int?
        private(set) var row: Int?
        private(set) var marker: String?
        let paragraph = NSMutableParagraphStyle()
        private var font: NSFont
        private var color = NSColor.labelColor

        var attributes: [NSAttributedString.Key: Any] {
            var result: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: color, .paragraphStyle: paragraph,
            ]
            if isCode { result[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.1) }
            return result
        }

        init(_ components: [PresentationIntent.IntentType], fontSize: CGFloat) {
            font = .systemFont(ofSize: fontSize)
            var listDepth = 0, quoteDepth = 0, ordered = false, ordinal = 1, header: Int?
            var columns = 0, headerRow = false
            // The innermost component comes first.
            for component in components {
                switch component.kind {
                case .header(let level): header = level
                case .orderedList:
                    if listDepth == 0 { ordered = true }
                    listDepth += 1
                case .unorderedList: listDepth += 1
                case .listItem(let number):
                    if listItem == nil {
                        listItem = component.identity
                        ordinal = number
                    }
                case .codeBlock: isCode = true
                case .blockQuote: quoteDepth += 1
                case .table(let tableColumns): columns = tableColumns.count
                case .tableHeaderRow:
                    row = component.identity
                    headerRow = true
                case .tableRow: row = component.identity
                case .thematicBreak: isRule = true
                default: break
                }
            }

            paragraph.lineSpacing = 2
            paragraph.paragraphSpacing = fontSize * 0.6
            let indent = CGFloat(quoteDepth) * 18
            paragraph.firstLineHeadIndent = indent
            paragraph.headIndent = indent

            if let header {
                let scale: [CGFloat] = [1.8, 1.5, 1.25, 1.1]
                font = .boldSystemFont(ofSize: fontSize * (header <= scale.count ? scale[header - 1] : 1))
                paragraph.paragraphSpacingBefore = fontSize * 0.5
            }
            if listDepth > 0 {
                let step: CGFloat = 24
                marker = ordered ? "\(ordinal)." : listDepth > 1 ? "◦" : "•"
                paragraph.firstLineHeadIndent = indent + step * CGFloat(listDepth - 1) + 4
                paragraph.headIndent = indent + step * CGFloat(listDepth) + 4
                paragraph.tabStops = [NSTextTab(textAlignment: .left, location: paragraph.headIndent)]
                paragraph.paragraphSpacing = fontSize * 0.25
            }
            if isCode {
                font = .monospacedSystemFont(ofSize: fontSize - 1, weight: .regular)
                paragraph.paragraphSpacing = 0
            }
            if row != nil {
                paragraph.tabStops = (1...max(columns, 1)).map {
                    NSTextTab(textAlignment: .left, location: indent + CGFloat($0) * 170)
                }
                paragraph.paragraphSpacing = fontSize * 0.3
                if headerRow { font = .boldSystemFont(ofSize: fontSize) }
            }
            if quoteDepth > 0 { color = .secondaryLabelColor }
            if isRule { color = .tertiaryLabelColor }
        }
    }
}
