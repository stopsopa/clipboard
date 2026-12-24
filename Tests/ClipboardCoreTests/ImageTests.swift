import AppKit
import Testing
@testable import ClipboardCore

/// A white image with a fully transparent top left quarter.
func testImage(_ width: Int = 80, _ height: Int = 60) -> CGImage {
    let context = ImageCodec.context(width: width, height: height)!
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.clear(CGRect(x: 0, y: height / 2, width: width / 2, height: height / 2))
    return context.makeImage()!
}

/// Red, green, blue, alpha of a pixel; x and y count from the top left corner.
func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
    let context = ImageCodec.context(width: 1, height: 1)!
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
    return (0..<4).map { Int(bytes[$0]) }
}

@Suite struct ImageCodecTests {
    @Test(arguments: ImageFormat.allCases)
    func encodesAndDecodes(format: ImageFormat) throws {
        let data = try #require(ImageCodec.encode(testImage(), as: format, quality: 1))
        let content = try #require(TypeDetector.image(from: data))
        #expect(content.mime == format.mime)
        #expect(content.width == 80 && content.height == 60)
        let decoded = try #require(ImageCodec.decode(data))
        #expect(pixel(decoded, 60, 40)[0] > 240)
        // Only JPEG loses the transparent quarter.
        #expect((pixel(decoded, 10, 10)[3] < 30) == format.hasTransparency)
    }

    @Test func scales() throws {
        let small = try #require(ImageCodec.scaled(testImage(), width: 40, height: 30))
        #expect(small.width == 40 && small.height == 30)
        #expect(pixel(small, 5, 5)[3] < 30 && pixel(small, 30, 20)[3] == 255)
    }

    @Test func lowerQualityIsSmaller() throws {
        let photo = try #require(ImageCodec.scaled(testImage(8, 6), width: 400, height: 300))
        let high = try #require(ImageCodec.encode(photo, as: .jpeg, quality: 0.95))
        let low = try #require(ImageCodec.encode(photo, as: .jpeg, quality: 0.1))
        #expect(low.count < high.count)
    }
}

@Suite struct ShapeTests {
    @Test func flattenDrawsShapesAndCrops() throws {
        let box = Annotation(kind: .rectangle, start: CGPoint(x: 50, y: 35), end: CGPoint(x: 70, y: 55), lineWidth: 4)
        let full = try #require(ShapeRenderer.flatten(testImage(), shapes: [box], crop: nil))
        #expect(full.width == 80 && full.height == 60)
        let edge = pixel(full, 50, 45), inside = pixel(full, 60, 45)
        #expect(edge[0] > 200 && edge[1] < 120)
        #expect(inside[0] > 240 && inside[1] > 240)

        let cut = try #require(ShapeRenderer.flatten(
            testImage(), shapes: [box], crop: CGRect(x: 40, y: 30, width: 40, height: 30)))
        #expect(cut.width == 40 && cut.height == 30)
        // The same edge, moved by the origin of the crop.
        #expect(pixel(cut, 10, 15)[1] < 120)
    }

    @Test func drawsEveryKind() throws {
        let base = testImage(200, 100)
        for kind in [Annotation.Kind.line, .arrow, .oval, .text("Hi")] {
            let shape = Annotation(kind: kind, start: CGPoint(x: 110, y: 55), end: CGPoint(x: 190, y: 90), fontSize: 30)
            let image = try #require(ShapeRenderer.flatten(base, shapes: [shape], crop: nil))
            let changed = (0..<200).contains { x in (50..<100).contains { y in pixel(image, x, y)[1] < 200 } }
            #expect(changed, "\(kind)")
        }
    }

    @Test func hitTesting() {
        var line = Annotation(kind: .line, start: .zero, end: CGPoint(x: 100, y: 0), lineWidth: 2)
        #expect(line.contains(CGPoint(x: 50, y: 3), tolerance: 3))
        #expect(!line.contains(CGPoint(x: 50, y: 20), tolerance: 3))
        line.move(by: CGSize(width: 0, height: 20))
        #expect(line.contains(CGPoint(x: 50, y: 20), tolerance: 0))
        let text = Annotation(kind: .text("Hello"), start: CGPoint(x: 10, y: 10), end: .zero)
        #expect(text.bounds.width > 20 && text.contains(CGPoint(x: 15, y: 15), tolerance: 0))
    }
}

@Suite struct CropTests {
    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 200)

    @Test func keepsRatioByDefault() {
        let rect = CropMath.drag(
            bounds, handle: .bottomRight, by: CGSize(width: -100, height: -10), in: bounds, ratio: 2)
        // A corner takes the larger of the two frames the mouse asks for.
        #expect(rect == CGRect(x: 0, y: 0, width: 380, height: 190))
        let edge = CropMath.drag(bounds, handle: .left, by: CGSize(width: 200, height: 0), in: bounds, ratio: 2)
        #expect(edge == CGRect(x: 200, y: 50, width: 200, height: 100))
    }

    @Test func freeWithoutRatio() {
        let rect = CropMath.drag(
            bounds, handle: .bottomRight, by: CGSize(width: -100, height: -10), in: bounds, ratio: nil)
        #expect(rect == CGRect(x: 0, y: 0, width: 300, height: 190))
    }

    @Test func staysInsideAndNotTooSmall() {
        let start = CGRect(x: 100, y: 50, width: 200, height: 100)
        let grown = CropMath.drag(start, handle: .topLeft, by: CGSize(width: -900, height: -900), in: bounds, ratio: 2)
        #expect(bounds.contains(grown) && abs(grown.width / grown.height - 2) < 0.001)
        let tiny = CropMath.drag(start, handle: .right, by: CGSize(width: -900, height: 0), in: bounds, ratio: nil)
        #expect(tiny.width == CropMath.minSide)
        // No room for the smallest frame of the ratio next to the edge: the frame stays.
        let corner = CGRect(x: 390, y: 0, width: 10, height: 100)
        let squeezed = CropMath.drag(
            corner, handle: .bottom, by: CGSize(width: 0, height: 100), in: bounds, ratio: 0.1)
        #expect(min(squeezed.width, squeezed.height) >= CropMath.minSide && bounds.contains(squeezed))
        let narrow = CGRect(x: 396, y: 0, width: 4, height: 40)
        #expect(CropMath.drag(narrow, handle: .bottom, by: CGSize(width: 0, height: 20), in: bounds, ratio: 0.1) == narrow)
        let moved = CropMath.drag(start, handle: .move, by: CGSize(width: 900, height: 900), in: bounds, ratio: 2)
        #expect(moved == CGRect(x: 200, y: 100, width: 200, height: 100))
    }
}

@Suite struct CpavifTokenTests {
    @Test func roundTrip() throws {
        let png = try #require(TypeDetector.image(from: ImageCodec.encode(testImage(), as: .png, quality: 1)!))
        let token = try #require(CpavifToken.string(for: png, quality: 0.6))
        #expect(token.hasPrefix("cpavif_"))
        // Only digits and letters, so a double click selects the whole text.
        #expect(token.dropFirst(7).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) })

        let image = try #require(CpavifToken.decode("  \(token)\n"))
        #expect(image.mime == "image/avif" && image.width == 80 && image.height == 60)
        // An AVIF is used as it is, and copying the text gives the image back.
        #expect(CpavifToken.string(for: image, quality: 0.1) == token)
        #expect(TypeDetector.resolve(.text(token)) == image)
    }

    @Test func readsTheFirstFormat() throws {
        let avif = try #require(ImageCodec.encode(testImage(), as: .avif, quality: 0.5))
        let standard = avif.base64EncodedString()
        let urlSafe = standard.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        #expect(CpavifToken.decode("cpavif_" + standard)?.data == avif)
        #expect(CpavifToken.decode("cpavif_" + urlSafe)?.data == avif)
    }

    @Test func ignoresLineBreaksAndSpaces() throws {
        let avif = try #require(ImageCodec.encode(testImage(), as: .avif, quality: 0.5))
        let token = CpavifToken.string(from: avif)
        var wrapped = ""
        for (index, character) in token.enumerated() {
            wrapped.append(character)
            if index % 40 == 39 { wrapped += index % 80 == 79 ? " \n  " : "\r\n" }
        }
        #expect(wrapped.count > token.count + 10)
        #expect(CpavifToken.decode(wrapped)?.data == avif)
    }

    @Test func base62KeepsEveryByte() {
        for count in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 15, 16, 17, 255, 1000] {
            for fill in [UInt8(0), 255] {
                var data = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 11) })
                if count > 0 { data[0] = fill; data[count - 1] = fill }
                let text = CpavifToken.base62(data)
                #expect(CpavifToken.data(base62: Array(text.utf8)) == data, "\(count) bytes")
                #expect(text.count <= count * 11 / 8 + 2)
            }
        }
        #expect(CpavifToken.data(base62: Array("zzzzzzzzzzz".utf8)) == nil)
        #expect(CpavifToken.data(base62: Array("a".utf8)) == nil)
        #expect(CpavifToken.data(base62: Array("ab-".utf8)) == nil)
    }

    @Test func rejectsEverythingElse() {
        let token = CpavifToken.string(from: ImageCodec.encode(testImage(), as: .avif, quality: 0.5)!)
        #expect(CpavifToken.decode("see \(token)") == nil)
        #expect(CpavifToken.decode("\(token) and more") == nil)
        #expect(CpavifToken.decode("\(token)\n\(token)") == nil)
        let png = CpavifToken.base62(ImageCodec.encode(testImage(), as: .png, quality: 1)!)
        #expect(CpavifToken.decode("cpavif_" + png) == nil)
        #expect(CpavifToken.decode("cpavif_") == nil)
        #expect(CpavifToken.decode("cpavif_aGVsbG8") == nil)
        #expect(CpavifToken.string(for: .init(text: "x"), quality: 0.5) == nil)
        #expect(TypeDetector.resolve(.text("cpavif_nope")) == ClipContent(text: "cpavif_nope"))
    }
}

@Suite struct VersionTests {
    private func image(_ width: Int = 80) -> ClipContent {
        TypeDetector.image(from: ImageCodec.encode(testImage(width, 60), as: .png, quality: 1)!)!
    }

    /// Copying the cpavif_ text of an image which is in the history must not save it again.
    @Test func textOfAStoredImageFindsIt() throws {
        let store = try makeStore()
        let screenshot = try store.add(image(), sourceApp: nil, limit: 0)
        let avifVersion = try #require(TypeDetector.image(
            from: ImageCodec.encode(testImage(40, 60), as: .avif, quality: 0.5)!))
        let version = try store.addVersion(avifVersion, parent: screenshot)
        try store.add(.init(text: "newer"), sourceApp: nil, limit: 0)

        // A version made by the editor: its text holds the stored file itself.
        let fromVersion = try #require(CpavifToken.decode(CpavifToken.string(for: avifVersion)!))
        #expect(try store.useExisting(tokenImage: fromVersion) == version)
        #expect(try store.list(sort: .recentlyUsed).first?.id == screenshot)

        // A PNG had to be converted for its text, so the files differ: found by what was remembered.
        let stored = try #require(try store.content(id: screenshot))
        let avif = try #require(CpavifToken.avif(for: stored))
        let fromPng = try #require(CpavifToken.decode(CpavifToken.string(from: avif)))
        #expect(try store.useExisting(tokenImage: fromPng) == nil)
        try store.rememberToken(avif: avif, item: screenshot)
        #expect(try store.useExisting(tokenImage: fromPng) == screenshot)

        // Deleting the image forgets its texts.
        try store.delete(id: screenshot)
        #expect(try store.useExisting(tokenImage: fromPng) == nil)
        #expect(try store.useExisting(tokenImage: fromVersion) == nil)
        #expect(try store.count() == 1)
    }

    @Test func versionsBelongToTheirImage() throws {
        let store = try makeStore()
        let parent = try store.add(image(), sourceApp: nil, limit: 0)
        try store.add(.init(text: "newer"), sourceApp: nil, limit: 0)
        let first = try store.addVersion(image(40), parent: parent)
        let second = try store.addVersion(image(20), parent: parent)
        #expect(try store.addVersion(image(20), parent: parent) == second)

        let list = try store.list(sort: .recentlyUsed)
        #expect(list.count == 2 && list[0].id == parent && list[0].versionCount == 2)
        #expect(try store.count() == 2)
        let versions = try store.versions(of: parent)
        #expect(versions.map(\.id) == [second, first])
        #expect(versions[0].parentID == parent && versions[0].width == 20 && versions[0].byteSize > 0)
        #expect(try store.content(id: first)?.width == 40)

        // The same picture may be a version of another image too, or an item of its own.
        let other = try store.add(image(30), sourceApp: nil, limit: 0)
        #expect(try store.addVersion(image(20), parent: other) != second)
        #expect(try store.add(image(20), sourceApp: nil, limit: 0) != second)
    }

    @Test func pastingAVersionMovesItsImageUp() throws {
        let store = try makeStore()
        let parent = try store.add(image(), sourceApp: nil, limit: 0)
        let version = try store.addVersion(image(40), parent: parent)
        let text = try store.add(.init(text: "newer"), sourceApp: nil, limit: 0)
        #expect(try store.list(sort: .recentlyUsed).map(\.id) == [text, parent])
        try store.markPasted(id: version)
        #expect(try store.list(sort: .recentlyUsed).map(\.id) == [parent, text])
    }

    @Test func versionsLeaveWithTheirImage() throws {
        let store = try makeStore()
        let parent = try store.add(image(), sourceApp: nil, limit: 0)
        for width in [10, 20, 30] { try store.addVersion(image(width), parent: parent) }
        // Versions don't count towards the limit...
        try store.add(.init(text: "a"), sourceApp: nil, limit: 2)
        #expect(try store.count() == 2)
        #expect(try store.versions(of: parent).count == 3)
        // ...and are removed when their image is pushed out or deleted.
        try store.add(.init(text: "b"), sourceApp: nil, limit: 2)
        try store.add(.init(text: "c"), sourceApp: nil, limit: 2)
        #expect(try store.versions(of: parent).isEmpty)

        let again = try store.add(image(), sourceApp: nil, limit: 0)
        let version = try store.addVersion(image(10), parent: again)
        try store.delete(id: again)
        #expect(try store.content(id: version) == nil)
    }

    @Test func upgradesADatabaseOfTheFirstVersion() throws {
        let path = NSTemporaryDirectory() + "clipboard-tests/\(UUID().uuidString).sqlite"
        try FileManager.default.createDirectory(
            atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let sqlite = Process()
        sqlite.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        sqlite.arguments = [path, """
            CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY);
            INSERT INTO grdb_migrations VALUES ('v1');
            CREATE TABLE items (id INTEGER PRIMARY KEY, mime TEXT NOT NULL, text TEXT, data BLOB,
              hash TEXT NOT NULL UNIQUE, byte_size INTEGER NOT NULL, width INTEGER, height INTEGER,
              source_app TEXT, created_at INTEGER NOT NULL, last_used_at INTEGER NOT NULL,
              paste_count INTEGER NOT NULL DEFAULT 0, transform_error TEXT,
              CHECK ((text IS NULL) <> (data IS NULL)));
            INSERT INTO items (mime, text, hash, byte_size, created_at, last_used_at)
              VALUES ('text/plain', 'old', 'h', 3, 1, 1);
            """]
        try sqlite.run()
        sqlite.waitUntilExit()
        // sqlite3 creates the file readable by everybody, which the store refuses.
        try DatabasePermissions.fix(path)

        let store = try ItemStore(path: path, create: false)
        #expect(try store.list(sort: .newest).map(\.textStart) == ["old"])
        let parent = try store.add(image(), sourceApp: nil, limit: 0)
        try store.addVersion(image(20), parent: parent)
        #expect(try store.versions(of: parent).count == 1)
    }
}
