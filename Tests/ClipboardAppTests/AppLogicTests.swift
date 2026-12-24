import AppKit
import Carbon.HIToolbox
import Testing
@testable import ClipboardApp
@testable import ClipboardCore

/*
 Tests of the app target, for the parts of it which are plain calculation: texts of shortcuts,
 the sections of a row, sizes and places of windows, what is taken from the settings file.

 Windows, the clipboard, the global shortcut and the paste into another app are not covered
 here: they need a running app and a person (see CONTEXT.md).

 Only keys which every keyboard layout has (f5, space) are used, so the tests don't depend
 on the layout of the machine which runs them.
 */

private func item(mime: String = "text/plain", text: String? = "text", versions: Int = 0) -> ItemSummary {
    ItemSummary(
        id: 1, mime: mime, textStart: text, width: 800, height: 600, sourceApp: nil, transformError: nil,
        createdAt: 1, byteSize: 10, parentID: nil, versionCount: versions)
}

@MainActor @Suite struct ShortcutTests {
    @Test func textOfAShortcutReadsBack() {
        let shortcut = Shortcut(keyCode: kVK_F5, modifiers: [.command, .shift])
        #expect(shortcut.text == "shift+cmd+f5")
        #expect(Shortcut(text: shortcut.text) == shortcut)
        #expect(Shortcut(text: " Ctrl + Space ") == Shortcut(keyCode: kVK_Space, modifiers: .control))
        #expect(Shortcut(text: "option+⌘+f5") == Shortcut(keyCode: kVK_F5, modifiers: [.option, .command]))
    }

    @Test func partsOfATextDontNeedTheKeyToExist() {
        #expect(Shortcut.parts(of: "cmd+no such key")?.key == "no such key")
        #expect(Shortcut.parts(of: "cmd++")?.key == "+")
        #expect(Shortcut.parts(of: "cmd++")?.modifiers == .command)
        #expect(Shortcut.parts(of: "hyper+f5") == nil)
        #expect(Shortcut.parts(of: "cmd+") == nil)
        #expect(Shortcut(text: "cmd+no such key") == nil)
    }

    @Test func aKeyAloneIsUsableOnlyWhenItIsAFunctionKey() {
        #expect(Shortcut(keyCode: kVK_F5, modifiers: []).isUsable)
        #expect(!Shortcut(keyCode: kVK_Space, modifiers: []).isUsable)
        #expect(!Shortcut(keyCode: kVK_Space, modifiers: .shift).isUsable)
        #expect(Shortcut(keyCode: kVK_Space, modifiers: .option).isUsable)
    }
}

@MainActor @Suite struct ConfigTests {
    private func file(open: String, search: String) -> SettingsFile {
        var file = Config().settingsFile
        file.openShortcut = open
        file.searchShortcut = search
        return file
    }

    @Test func takesTheShortcutsOfTheFile() throws {
        var config = Config()
        #expect(try config.apply(file(open: "ctrl+f5", search: "ctrl+space")).isEmpty)
        #expect(config.openShortcut == Shortcut(keyCode: kVK_F5, modifiers: .control))
        #expect(config.searchShortcut == Shortcut(keyCode: kVK_Space, modifiers: .control))
    }

    /// A file written with another keyboard layout: that shortcut stays, the rest is taken.
    @Test func keepsAShortcutWhoseKeyTheLayoutDoesNotHave() throws {
        var config = Config()
        let before = config.openShortcut
        var settings = file(open: "cmd+no such key", search: "ctrl+space")
        settings.maxItems = 7
        #expect(try config.apply(settings) == ["open_shortcut"])
        #expect(config.openShortcut == before)
        #expect(config.searchShortcut == Shortcut(keyCode: kVK_Space, modifiers: .control))
        #expect(config.itemLimit == 7)
    }

    @Test func refusesWhatCanNotWork() {
        var config = Config()
        // No modifier, an unknown modifier, and the same keys for both.
        #expect(throws: SettingsFile.ParseError.self) { try config.apply(file(open: "space", search: "ctrl+f5")) }
        #expect(throws: SettingsFile.ParseError.self) { try config.apply(file(open: "hyper+f5", search: "ctrl+f5")) }
        #expect(throws: SettingsFile.ParseError.self) { try config.apply(file(open: "ctrl+f5", search: "ctrl+f5")) }
    }

    @Test func scriptsKeepTheirIdentityByPosition() throws {
        var config = Config()
        config.transformers = [Transformer(label: "a"), Transformer(label: "b")]
        let ids = config.transformers.map(\.id)
        var settings = config.settingsFile
        settings.transformers = [Transformer(label: "a2"), Transformer(label: "b2"), Transformer(label: "c")]
        try config.apply(settings)
        #expect(config.transformers.map(\.label) == ["a2", "b2", "c"])
        #expect(Array(config.transformers.map(\.id).prefix(2)) == ids)
    }
}

@Suite struct RowTests {
    @Test func sectionsOfARow() {
        let text = item(), image = item(mime: "image/png", text: nil)
        let colour = item(mime: ColorValue.mime, text: "#ff0000")
        #expect(RowSection.at(x: 10, width: 300, item: text) == .paste)
        #expect(RowSection.at(x: 150, width: 300, item: text) == .preview)
        // A text has nothing to edit, its preview reaches to the right edge.
        #expect(RowSection.at(x: 290, width: 300, item: text) == .preview)
        #expect(RowSection.at(x: 150, width: 300, item: image) == .preview)
        #expect(RowSection.at(x: 290, width: 300, item: image) == .edit)
        // The whole row of a colour pastes.
        #expect(RowSection.at(x: 290, width: 300, item: colour) == .paste)

        #expect(RowSection.edit.span(width: 300, item: text) == nil)
        #expect(RowSection.preview.span(width: 300, item: colour) == nil)
        let preview = RowSection.preview.span(width: 300, item: image)
        #expect(preview?.min == 100 && preview?.max == 200)
        #expect(RowSection.paste.span(width: 300, item: colour)?.max == 300)
    }

    @Test func previewLinesAndHeights() {
        var config = Config()
        config.previewLines = 2
        config.thumbnailWidth = 400
        config.thumbnailHeight = 120
        let layout = RowLayout(config: config)
        #expect(layout.previewLines(item(text: "\n  \nfirst\tx\nsecond\nthird")) == ["first    x", "second"])
        #expect(layout.previewLines(item(text: " \n ")) == ["(only whitespace)"])
        #expect(layout.previewLines(item(text: "one\n\n")) == ["one"])
        #expect(layout.height(item(text: "one")) == RowLayout.lineHeight + 2 * RowLayout.padding)
        // 800 x 600 into 400 x 120: the height decides.
        let size = layout.thumbnailSize(item(mime: "image/png", text: nil))
        #expect(size == CGSize(width: 160, height: 120))
        #expect(layout.height(item(mime: ColorValue.mime, text: "#ff0000"))
            == RowLayout.colorHeight + 2 * RowLayout.padding)
    }
}

@MainActor @Suite struct WindowGeometryTests {
    /// The top left corner stays, screen coordinates grow upwards.
    @Test func resizeKeepsTheTopLeftCorner() {
        let frame = NSRect(x: 100, y: 100, width: 400, height: 300)
        let minimum = CGSize(width: 200, height: 150)
        #expect(ResizeGrip.resize(frame, by: CGSize(width: 50, height: -40), minimum: minimum)
            == NSRect(x: 100, y: 60, width: 450, height: 340))
        #expect(ResizeGrip.resize(frame, by: CGSize(width: -900, height: 900), minimum: minimum)
            == NSRect(x: 100, y: 250, width: 200, height: 150))
    }

    @Test func previewTakesTheWiderSideOfThePopup() {
        let screen = NSRect(x: 0, y: 0, width: 2000, height: 1000)
        let right = PreviewPanel.area(beside: NSRect(x: 100, y: 200, width: 700, height: 600), in: screen)
        #expect(right.minX == 808 && right.maxX == 1992)
        let left = PreviewPanel.area(beside: NSRect(x: 1200, y: 200, width: 700, height: 600), in: screen)
        #expect(left.minX == 8 && left.maxX == 1192)
        // No side is wide enough: most of the screen, over the popup.
        let small = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let over = PreviewPanel.area(beside: NSRect(x: 150, y: 100, width: 700, height: 600), in: small)
        #expect(over == small.insetBy(dx: 100, dy: 80))
    }
}
