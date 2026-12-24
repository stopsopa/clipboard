import Foundation
import Testing
@testable import ClipboardCore

@Suite struct ColorTests {
    @Test func readsAndWritesHex() {
        #expect(ColorValue(hex: "#FF8800") == ColorValue(red: 255, green: 136, blue: 0))
        #expect(ColorValue(hex: " ff8800\n") == ColorValue(red: 255, green: 136, blue: 0))
        #expect(ColorValue(red: 255, green: 136, blue: 0).hex == "#ff8800")
        #expect(ColorValue(hex: "#ff88") == nil)
        #expect(ColorValue(hex: "#ff88zz") == nil)
        #expect(ColorValue(hex: "+f8800") == nil)
    }

    @Test func derivesAllFormats() {
        let formats = ColorFormats.all(ColorValue(red: 255, green: 136, blue: 0))
        let values = Dictionary(uniqueKeysWithValues: formats.map { ($0.name, $0.value) })
        #expect(formats.first?.value == "#ff8800")
        #expect(values["HEX uppercase"] == "#FF8800")
        #expect(values["HEX without #"] == "ff8800")
        #expect(values["RGB"] == "rgb(255, 136, 0)")
        #expect(values["HSL"] == "hsl(32, 100%, 50%)")
    }

    @Test func oklchMatchesCSS() {
        let values = { (color: ColorValue) in ColorFormats.all(color).first { $0.name == "OKLCH" }?.value }
        #expect(values(ColorValue(red: 255, green: 0, blue: 0)) == "oklch(62.8% 0.258 29.2)")
        #expect(values(ColorValue(red: 255, green: 255, blue: 255)) == "oklch(100% 0 0)")
        #expect(values(ColorValue(red: 0, green: 0, blue: 0)) == "oklch(0% 0 0)")
    }

    @Test func greysHaveNoHue() {
        #expect(ColorFormats.hsl(ColorValue(red: 128, green: 128, blue: 128)) == (0, 0, 50))
    }

    @Test func colourIsItsOwnTypeInTheStore() throws {
        let store = try makeStore()
        let color = ClipContent(mime: ColorValue.mime, data: Data("#ff8800".utf8))
        let id = try store.add(color, sourceApp: nil, limit: 0)
        // The same text copied as plain text is another item.
        #expect(try store.add(.init(text: "#ff8800"), sourceApp: nil, limit: 0) != id)
        #expect(try store.add(color, sourceApp: nil, limit: 0) == id)
        let item = try #require(try store.list(sort: .newest).first { $0.id == id })
        #expect(item.color == ColorValue(red: 255, green: 136, blue: 0))
        #expect(try store.content(id: id)?.text == "#ff8800")
    }
}
