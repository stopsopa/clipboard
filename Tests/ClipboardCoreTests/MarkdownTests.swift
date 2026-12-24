import AppKit
import Testing
@testable import ClipboardCore

@Suite struct MarkdownTests {
    private let source = """
        # Title

        Some **bold**, *italic*, `code`, ~~gone~~ and a [link](https://example.com).

        - one
        - two
          - nested

        1. first

           more of first
        2. second

        > quoted

        ```sh
        echo hi
          indented
        ```

        | a | b |
        | --- | --- |
        | 1 | 2 |
        """

    private func attributes(of word: String, in text: NSAttributedString) -> [NSAttributedString.Key: Any] {
        text.attributes(at: (text.string as NSString).range(of: word).location, effectiveRange: nil)
    }

    private func font(of word: String, in text: NSAttributedString) -> NSFont {
        attributes(of: word, in: text)[.font] as! NSFont
    }

    @Test func blocksGetLinesBulletsAndColumns() {
        let text = MarkdownRenderer.render(source).string
        #expect(text.hasPrefix("Title\nSome bold, italic, code, gone and a link.\n"))
        #expect(text.contains("•\tone\n•\ttwo\n◦\tnested\n"))
        // The second paragraph of a list item has no number of its own.
        #expect(text.contains("1.\tfirst\nmore of first\n2.\tsecond\n"))
        #expect(text.contains("quoted\necho hi\n  indented\n"))
        #expect(text.hasSuffix("a\tb\n1\t2"))
        #expect(!text.contains("#") && !text.contains("*") && !text.contains("`") && !text.contains("|"))
    }

    @Test func piecesGetTheirLook() {
        let text = MarkdownRenderer.render(source, fontSize: 14)
        #expect(font(of: "Title", in: text).pointSize > 20)
        #expect(font(of: "Some", in: text).pointSize == 14)
        #expect(font(of: "bold", in: text).fontDescriptor.symbolicTraits.contains(.bold))
        #expect(font(of: "italic", in: text).fontDescriptor.symbolicTraits.contains(.italic))
        #expect(font(of: "code", in: text).isFixedPitch && font(of: "echo", in: text).isFixedPitch)
        #expect(attributes(of: "gone", in: text)[.strikethroughStyle] != nil)
        #expect(attributes(of: "link", in: text)[.link] as? URL == URL(string: "https://example.com"))
        #expect(font(of: "a\t", in: text).fontDescriptor.symbolicTraits.contains(.bold))
        let nested = attributes(of: "nested", in: text)[.paragraphStyle] as! NSParagraphStyle
        let top = attributes(of: "one", in: text)[.paragraphStyle] as! NSParagraphStyle
        #expect(nested.headIndent > top.headIndent)
    }

    @Test func plainTextStaysAsItIs() {
        #expect(MarkdownRenderer.render("just a line").string == "just a line")
        #expect(MarkdownRenderer.render("").string == "")
        // A text above the limit is cut, whatever the parser makes of it.
        let long = String(repeating: "a", count: MarkdownRenderer.maxLength + 10)
        #expect(MarkdownRenderer.render(long).string.count == MarkdownRenderer.maxLength)
    }
}
