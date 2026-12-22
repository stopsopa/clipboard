import AppKit
import ClipboardCore

/// Puts content on the clipboard and presses ⌘V in the frontmost app.
enum Paster {
    enum PasteError: LocalizedError {
        case notConvertible

        var errorDescription: String? { "The image could not be converted to cpavif_ text." }
    }

    /// Builds the clipboard entry. Converts images and writes files, so call it off the main
    /// thread. `mode` matters only for an image; `itemID` names the file of the file mode.
    /// `onToken` gets the AVIF file written as cpavif_ text, to remember where it came from.
    static func representations(
        of content: ClipContent, mode: ImagePasteMode = .image, itemID: Int64 = 0,
        onToken: (Data) -> Void = { _ in }
    ) throws -> [(NSPasteboard.PasteboardType, Data)] {
        var result: [(NSPasteboard.PasteboardType, Data)] = [(PasteboardMonitor.ownContent, Data())]
        if content.isText {
            result.append((.string, content.data))
            return result
        }
        switch mode {
        case .image:
            if let type = TypeDetector.imageTypes.first(where: { $0.value == content.mime })?.key {
                result.append((.init(type), content.data))
            }
            // Many apps accept only PNG, so other formats get a PNG copy next to the original.
            if content.mime != "image/png", let png = TypeDetector.pngData(from: content.data) {
                result.append((.png, png))
            }
        case .file:
            result.append((.string, Data(try temporaryFile(for: content, itemID: itemID).utf8)))
        case .text:
            guard let avif = CpavifToken.avif(for: content) else { throw PasteError.notConvertible }
            onToken(avif)
            result.append((.string, Data(CpavifToken.string(from: avif).utf8)))
        }
        return result
    }

    /// Where images pasted "as a path" are written. Inside the private temporary folder of
    /// the user, which macOS cleans on its own; files older than a week are removed here too.
    static let temporaryFolder = FileManager.default.temporaryDirectory
        .appending(path: "Clipboard", directoryHint: .isDirectory)

    /// Writes the image to a file and returns its path. The same item gets the same file.
    static func temporaryFile(for content: ClipContent, itemID: Int64) throws -> String {
        let files = FileManager.default
        try files.createDirectory(
            at: temporaryFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        for old in (try? files.contentsOfDirectory(
            at: temporaryFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let changed = try? old.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate, changed < weekAgo {
                try? files.removeItem(at: old)
            }
        }
        let subtype = content.mime.split(separator: "/").last.map(String.init) ?? "bin"
        let file = temporaryFolder.appending(path: "image-\(itemID).\(subtype == "jpeg" ? "jpg" : subtype)")
        try content.data.write(to: file, options: .atomic)
        try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return file.path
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
