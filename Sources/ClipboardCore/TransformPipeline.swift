import Foundation

public enum TransformPhase: String, Codable, CaseIterable, Sendable {
    case paste, copy
}

/// A user script registered in Settings.
public struct Transformer: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var label = ""
    /// May start with "~/" for the home folder.
    public var path = ""
    public var phase = TransformPhase.paste
    public var include: [String] = []
    public var exclude: [String] = []
    public var timeout = 5.0
    public var enabled = true

    public init(label: String = "", path: String = "") {
        self.label = label
        self.path = path
    }

    public func accepts(_ mime: String) -> Bool {
        MimeRule.matches(mime, include: include, exclude: exclude)
    }
}

public struct TransformFailure: LocalizedError, Identifiable, Sendable {
    public let id = UUID()
    public let date = Date()
    public let transformerID: UUID
    public let label: String
    public let reason: String
    public let stderr: String

    public var errorDescription: String? {
        "\(label): \(reason)" + (stderr.isEmpty ? "" : "\n\(stderr)")
    }
}

/// Runs enabled scripts in order, each one receiving the previous one's output.
public struct TransformPipeline: Sendable {
    public let transformers: [Transformer]
    public let searchPath: String

    public init(transformers: [Transformer], searchPath: String = ScriptRunner.defaultPath) {
        self.transformers = transformers
        self.searchPath = searchPath
    }

    /// Stops at the first failure. The type is detected again after every step, so rules
    /// always see what the script would really receive.
    public func run(
        _ content: ClipContent, phase: TransformPhase, sourceApp: String?
    ) throws -> ClipContent {
        var current = content
        for transformer in transformers
        where transformer.enabled && transformer.phase == phase && transformer.accepts(current.mime) {
            current = try step(transformer, current, sourceApp)
        }
        return current
    }

    private func step(
        _ transformer: Transformer, _ content: ClipContent, _ sourceApp: String?
    ) throws -> ClipContent {
        func failure(_ reason: String, _ stderr: String = "") -> TransformFailure {
            TransformFailure(
                transformerID: transformer.id, label: transformer.label, reason: reason, stderr: stderr)
        }
        do {
            let output = try ScriptRunner.run(
                script: transformer.path, input: content.data,
                environment: [
                    "PATH": searchPath,
                    "CLIP_MIME": content.mime,
                    "CLIP_SOURCE_APP": sourceApp ?? "",
                    "CLIP_PHASE": transformer.phase.rawValue,
                ],
                timeout: transformer.timeout)
            guard !output.isEmpty else { throw failure("the script printed nothing") }
            guard let result = TypeDetector.detect(output) else {
                throw failure("the output is neither UTF-8 text nor an image")
            }
            return result
        } catch let error as ScriptFailure {
            throw failure(error.reason, error.stderr)
        }
    }
}
