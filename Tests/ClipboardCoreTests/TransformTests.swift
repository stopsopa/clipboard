import AppKit
import Testing
@testable import ClipboardCore

@Suite struct TransformTests {
    private func script(_ body: String, include: [String] = [], exclude: [String] = []) throws -> Transformer {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "clipboard-tests")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: UUID().uuidString + ".sh")
        try body.write(to: file, atomically: true, encoding: .utf8)
        var transformer = Transformer(label: "t", path: file.path)
        transformer.include = include
        transformer.exclude = exclude
        return transformer
    }

    private func run(_ steps: [Transformer], _ content: ClipContent = .init(text: "a")) throws -> ClipContent {
        try TransformPipeline(transformers: steps).run(content, phase: .paste, sourceApp: "app")
    }

    @Test func mimeRules() {
        #expect(MimeRule.matches("text/plain", include: [], exclude: []))
        #expect(MimeRule.matches("image/png", include: ["image/*"], exclude: ["image/webp"]))
        #expect(!MimeRule.matches("image/webp", include: ["image/*"], exclude: ["image/webp"]))
        #expect(!MimeRule.matches("text/plain", include: ["image/*"], exclude: []))
        #expect(MimeRule.parse(" Text/*, image/png ") == ["text/*", "image/png"])
    }

    @Test func orderDecides() throws {
        let one = try script("cat; printf 1"), two = try script("cat; printf 2")
        #expect(try run([one, two]).text == "a12")
        #expect(try run([two, one]).text == "a21")
    }

    @Test func skipsDisabledOtherPhaseAndOtherTypes() throws {
        var off = try script("exit 1"); off.enabled = false
        var copy = try script("exit 1"); copy.phase = .copy
        let images = try script("exit 1", include: ["image/*"])
        #expect(try run([off, copy, images]).text == "a")
    }

    @Test func typeChangesMidChain() throws {
        let png = TypeDetector.image(from: bitmap().representation(using: .png, properties: [:])!)!
        let ocr = try script("cat > /dev/null; printf \"was ${CLIP_MIME}\"", include: ["image/*"])
        let text = try script("cat; printf '!'", include: ["text/*"])
        #expect(try run([ocr, text], png).text == "was image/png!")
        // An image passes through a script byte for byte.
        #expect(try run([script("cat")], png) == png)
    }

    @Test func failures() throws {
        func reason(_ body: String, timeout: Double = 5) throws -> TransformFailure? {
            var step = try script(body)
            step.timeout = timeout
            do { _ = try run([step]); return nil } catch { return error as? TransformFailure }
        }
        let exit = try reason("echo oops >&2; exit 3")
        #expect(exit?.reason == "exit code 3" && exit?.stderr == "oops")
        #expect(try reason("cat > /dev/null")?.reason == "the script printed nothing")
        let start = Date()
        #expect(try reason("sleep 20", timeout: 0.3)?.reason.hasPrefix("timed out") == true)
        #expect(try reason("sleep 20 & printf x", timeout: 0.3)?.reason.hasPrefix("timed out") == true)
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(throws: TransformFailure.self) { try run([Transformer(label: "x", path: "/nope.sh")]) }
    }

    /// A script which runs out of time is stopped together with what it started.
    @Test func timeLimitStopsTheChildrenToo() throws {
        let note = NSTemporaryDirectory() + "clipboard-tests/\(UUID().uuidString).pid"
        // The child keeps stdout, which holds the runner until the time limit.
        var step = try script("sleep 30 & echo $! > '\(note)'; printf x")
        step.timeout = 0.3
        #expect(throws: TransformFailure.self) { try run([step]) }
        let pid = try #require(pid_t(String(contentsOfFile: note, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)))
        // Gone at once after SIGTERM; a moment for the system to take it away.
        Thread.sleep(forTimeInterval: 0.3)
        #expect(kill(pid, 0) == -1 && errno == ESRCH)
    }

    @Test func largeInput() throws {
        let text = ClipContent(text: String(repeating: "0123456789abcdef", count: 20 * 65536))
        #expect(try run([script("cat")], text) == text)
        // A script that never reads stdin must not crash or block the app.
        #expect(try run([script("printf ok")], text).text == "ok")
    }
}
