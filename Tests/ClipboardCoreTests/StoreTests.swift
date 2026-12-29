import AppKit
import Testing
@testable import ClipboardCore

/// Creates a store in a temporary folder with a clock that moves 1 ms per call.
func makeStore(_ name: String = UUID().uuidString) throws -> ItemStore {
    let path = NSTemporaryDirectory() + "clipboard-tests/\(name).sqlite"
    let clock = Clock()
    return try ItemStore(path: path, create: true, now: { clock.next() })
}

final class Clock: @unchecked Sendable {
    private var time: Int64 = 0
    private let lock = NSLock()
    func next() -> Int64 { lock.withLock { time += 1; return time } }
}

func bitmap(_ width: Int = 4, _ height: Int = 3) -> NSBitmapImageRep {
    NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
}

@Suite struct StoreTests {
    @Test func duplicatesMoveToTop() throws {
        let store = try makeStore()
        let first = try store.add(.init(text: "a"), sourceApp: nil, limit: 0)
        try store.add(.init(text: "b"), sourceApp: nil, limit: 0)
        #expect(try store.add(.init(text: "a"), sourceApp: nil, limit: 0) == first)
        #expect(try store.list(sort: .recentlyUsed).map(\.textStart) == ["a", "b"])
        #expect(try store.list(sort: .newest).map(\.textStart) == ["b", "a"])
    }

    @Test func deletedContentLeavesTheFile() throws {
        let store = try makeStore()
        let id = try store.add(.init(text: "very-secret-text"), sourceApp: nil, limit: 0)
        try store.add(.init(text: "other"), sourceApp: nil, limit: 0)
        try store.delete(id: id)
        #expect(try store.list(sort: .newest).map(\.textStart) == ["other"])
        let file = try Data(contentsOf: URL(fileURLWithPath: store.path))
        #expect(file.range(of: Data("very-secret-text".utf8)) == nil)
        // The same content can be copied again.
        try store.add(.init(text: "very-secret-text"), sourceApp: nil, limit: 0)
        #expect(try store.count() == 2)
    }

    @Test func limitRemovesLeastRecentlyUsed() throws {
        let store = try makeStore()
        for text in ["a", "b", "a", "c"] { try store.add(.init(text: text), sourceApp: nil, limit: 2) }
        #expect(try store.list(sort: .recentlyUsed).map(\.textStart) == ["c", "a"])
    }

    @Test func sortOrders() throws {
        let store = try makeStore()
        let png = bitmap().representation(using: .png, properties: [:])!
        try store.add(TypeDetector.image(from: png)!, sourceApp: nil, limit: 0)
        let b = try store.add(.init(text: "banana"), sourceApp: nil, limit: 0)
        try store.add(.init(text: "Apple"), sourceApp: nil, limit: 0)
        try store.markPasted(id: b)
        #expect(try store.list(sort: .mostPasted).first?.id == b)
        #expect(try store.list(sort: .recentlyUsed).first?.id == b)
        #expect(try store.list(sort: .alphabetical).map(\.textStart) == ["Apple", "banana", nil])
        #expect(try store.list(sort: .alphabetical, reversed: true).map(\.textStart) == ["banana", "Apple", nil])
    }

    @Test func searchIgnoresCaseAndHidesImages() throws {
        let store = try makeStore()
        let png = bitmap().representation(using: .png, properties: [:])!
        try store.add(TypeDetector.image(from: png)!, sourceApp: nil, limit: 0)
        try store.add(.init(text: "zażółć GĘŚLĄ"), sourceApp: nil, limit: 0)
        try store.add(.init(text: "100%_x"), sourceApp: nil, limit: 0)
        #expect(try store.list(sort: .newest, search: "ŻÓŁĆ gęś").count == 1)
        #expect(try store.list(sort: .newest, search: "%").count == 1)
        #expect(try store.list(sort: .newest, type: .textOnly).map(\.mime) == ["text/plain", "text/plain"])
        #expect(try store.list(sort: .newest, type: .withoutText).map(\.mime) == ["image/png"])
        #expect(try store.list(sort: .newest, search: "%", type: .withoutText).isEmpty)
    }

    /// The window reads the history in pieces and shows the number of all items next to them.
    @Test func limitGivesTheFirstItemsAndCountAllOfThem() throws {
        let store = try makeStore()
        let png = bitmap().representation(using: .png, properties: [:])!
        try store.add(TypeDetector.image(from: png)!, sourceApp: nil, limit: 0)
        for text in ["a1", "b", "a2", "a3"] { try store.add(.init(text: text), sourceApp: nil, limit: 0) }
        #expect(try store.list(sort: .newest, limit: 2).map(\.textStart) == ["a3", "a2"])
        #expect(try store.list(sort: .newest, search: "a", limit: 2).map(\.textStart) == ["a3", "a2"])
        #expect(try store.list(sort: .newest, limit: 0).isEmpty)
        #expect(try store.list(sort: .newest, limit: nil).count == 5)
        #expect(try store.count(search: "") == 5)
        #expect(try store.count(search: "a") == 3)
        #expect(try store.count(search: "", type: .withoutText) == 1)
        #expect(try store.count(search: "a", type: .withoutText) == 0)
    }

    @Test func fileHandling() throws {
        let store = try makeStore()
        try store.add(.init(text: "a"), sourceApp: nil, limit: 0)
        let mode = try FileManager.default.attributesOfItem(atPath: store.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(!FileManager.default.fileExists(atPath: store.path + "-wal"))
        #expect(try ItemStore(path: store.path, create: false).count() == 1)

        let copy = try makeStore()
        try store.copyAll(to: copy)
        #expect(try copy.count() == 1)

        #expect(throws: StoreError.self) { try ItemStore(path: store.path + ".missing", create: false) }
    }
}

@Suite struct DatabasePermissionsTests {
    private func setMode(_ mode: Int, _ file: String) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file)
    }

    @Test func refusesAFileOthersCanOpen() throws {
        let path = try makeStore().path
        for mode in [0o644, 0o640, 0o604, 0o660, 0o606, 0o610, 0o601] {
            try setMode(mode, path)
            #expect(throws: StoreError.self) { try ItemStore(path: path, create: false) }
            #expect(throws: StoreError.self) { try DatabasePermissions.check(path) }
        }
        for mode in [0o600, 0o400, 0o700] {
            try setMode(mode, path)
            try DatabasePermissions.check(path)
        }
    }

    @Test func saysWhichFileAndFixesIt() throws {
        let store = try makeStore()
        try store.add(.init(text: "secret"), sourceApp: nil, limit: 0)
        let path = store.path, journal = path + "-journal"
        // A file SQLite left next to the history is checked too.
        FileManager.default.createFile(atPath: journal, contents: nil, attributes: [.posixPermissions: 0o644])
        do {
            try DatabasePermissions.check(path)
            Issue.record("the journal should be refused")
        } catch StoreError.unsafePermissions(let history, let file, let mode) {
            #expect(history == path && file == journal && mode == 0o644)
        }
        #expect(DatabasePermissions.command(for: path) == "chmod 600 '\(path)' '\(journal)'")

        try setMode(0o666, path)
        try DatabasePermissions.fix(path)
        #expect(DatabasePermissions.mode(of: path) == 0o600 && DatabasePermissions.mode(of: journal) == 0o600)
        try FileManager.default.removeItem(atPath: journal)
        #expect(try ItemStore(path: path, create: false).count() == 1)
    }

    @Test func commandQuotesThePath() {
        #expect(DatabasePermissions.command(for: "/nowhere/it's here.sqlite")
            == "chmod 600 '/nowhere/it'\\''s here.sqlite'")
    }
}

/// False where no pasteboard server answers: the self-hosted runner of the release has no
/// login session, so a board takes nothing and reading it gives nil.
private let pasteboardWorks: Bool = {
    let board = NSPasteboard(name: .init(UUID().uuidString))
    defer { board.releaseGlobally() }
    board.declareTypes([.string], owner: nil)
    board.setString("probe", forType: .string)
    return board.string(forType: .string) == "probe"
}()

@Suite struct TypeDetectorTests {
    private func pasteboard() -> NSPasteboard { NSPasteboard(name: .init(UUID().uuidString)) }

    @Test(.enabled(if: pasteboardWorks)) func textWinsOverImage() {
        let board = pasteboard()
        board.declareTypes([.tiff, .string], owner: nil)
        board.setData(bitmap().tiffRepresentation!, forType: .tiff)
        board.setString("cell", forType: .string)
        #expect(TypeDetector.resolve(TypeDetector.read(board)!) == ClipContent(text: "cell"))
    }

    /// Content above the limit is reported with its size and never becomes an item.
    @Test(.enabled(if: pasteboardWorks)) func tooLargeIsNotRead() {
        let board = pasteboard()
        board.setString("0123456789", forType: .string)
        guard case .tooLarge(10) = TypeDetector.read(board, maxBytes: 9) else {
            Issue.record("a text above the limit should be too large")
            return
        }
        guard case .text = TypeDetector.read(board, maxBytes: 10) else {
            Issue.record("a text at the limit should be read")
            return
        }
        let png = bitmap().representation(using: .png, properties: [:])!
        let images = pasteboard()
        images.setData(png, forType: .png)
        guard case .tooLarge(png.count) = TypeDetector.read(images, maxBytes: png.count - 1) else {
            Issue.record("an image above the limit should be too large")
            return
        }
        #expect(TypeDetector.resolve(.tooLarge(10)) == nil)
    }

    @Test(.enabled(if: pasteboardWorks)) func tiffBecomesPNG() {
        let board = pasteboard()
        board.declareTypes([.tiff], owner: nil)
        board.setData(bitmap(4, 3).tiffRepresentation!, forType: .tiff)
        let content = TypeDetector.resolve(TypeDetector.read(board)!)
        #expect(content?.mime == "image/png")
        #expect(content?.width == 4 && content?.height == 3)
    }

    @Test(.enabled(if: pasteboardWorks)) func files() throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = folder.appending(path: "a.bmp"), other = folder.appending(path: "b.txt")
        try bitmap().representation(using: .bmp, properties: [:])!.write(to: image)
        try Data("x".utf8).write(to: other)
        let board = pasteboard()
        board.clearContents()
        board.writeObjects([image as NSURL])
        #expect(TypeDetector.resolve(TypeDetector.read(board)!)?.mime == "image/bmp")
        board.clearContents()
        board.writeObjects([image as NSURL, other as NSURL])
        #expect(TypeDetector.resolve(TypeDetector.read(board)!)?.text?.split(separator: "\n").count == 2)
    }

    @Test(.enabled(if: pasteboardWorks)) func confidential() {
        let board = pasteboard()
        board.declareTypes([.string, .init("org.nspasteboard.ConcealedType")], owner: nil)
        #expect(TypeDetector.isConfidential(board))
    }

    @Test func bitmapLookalikeIsText() {
        #expect(TypeDetector.detect(Data("BM is a text".utf8))?.mime == "text/plain")
        #expect(TypeDetector.detect(Data([0xff, 0x00, 0x12])) == nil)
    }
}

@Test(arguments: [
    ("clipboard", "clipboard.sqlite"),
    ("clipboard.sqlite", "clipboard.sqlite"),
    ("clipboard.sqlite.sqlite", "clipboard.sqlite"),
    ("clipboard.db.sqlite", "clipboard.db"),
    ("clipboard.SQLITE3", "clipboard.SQLITE3"),
    ("my.history", "my.history.sqlite"),
])
func databaseFileName(typed: String, expected: String) {
    let folder = URL(fileURLWithPath: "/tmp/some.db")
    #expect(DatabaseFileName.normalize(folder.appending(path: typed)).path == "/tmp/some.db/" + expected)
}
