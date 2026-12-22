import AppKit
import ClipboardCore

/// Puts content on the clipboard and presses ⌘V in the frontmost app.
enum Paster {
    /// Builds the clipboard entry. Converts images, so call it off the main thread.
    /// `tokenQuality` (0 to 1) adds the "cpavif_..." text to an image.
    static func representations(
        of content: ClipContent, tokenQuality: Double? = nil
    ) -> [(NSPasteboard.PasteboardType, Data)] {
        var result: [(NSPasteboard.PasteboardType, Data)] = [(PasteboardMonitor.ownContent, Data())]
        if content.isText {
            result.append((.string, content.data))
            return result
        }
        if let type = TypeDetector.imageTypes.first(where: { $0.value == content.mime })?.key {
            result.append((.init(type), content.data))
        }
        // Many apps accept only PNG, so other formats get a PNG copy next to the original.
        if content.mime != "image/png", let png = TypeDetector.pngData(from: content.data) {
            result.append((.png, png))
        }
        // The same image as text, for targets which take only text. The target app picks
        // which representation it uses.
        if let tokenQuality, let token = CpavifToken.string(for: content, quality: tokenQuality) {
            result.append((.string, Data(token.utf8)))
        }
        return result
    }

    @MainActor static func write(_ representations: [(NSPasteboard.PasteboardType, Data)]) {
        let item = NSPasteboardItem()
        for (type, data) in representations { item.setData(data, forType: type) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    @MainActor static func pressPaste() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = KeyboardLayout.pasteKey
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }
}
