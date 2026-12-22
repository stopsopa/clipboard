import AppKit
import Carbon.HIToolbox
import ClipboardCore

/// Everything the user can change. Saved in UserDefaults as one JSON value.
struct Config: Codable, Equatable {
    var databasePath = NSHomeDirectory() + "/Library/Application Support/Clipboard/clipboard.sqlite"
    /// False only until the first history file has been created.
    var databaseCreated = false
    var itemLimit = 1000
    var openShortcut = Shortcut(keyCode: kVK_ANSI_Grave, modifiers: .command)
    var searchShortcut = Shortcut(keyCode: kVK_ANSI_F, modifiers: .command)
    var theme = Theme.system
    /// Quality (5 - 99) of images converted to AVIF when they are pasted as "cpavif_..." text.
    var tokenQuality = 60
    /// Experimental: show the image when such a text is selected in another app.
    var previewSelectedTokens = false
    /// Place of the comparison bar in the image editor, 0 = left edge, 1 = right edge.
    var editorCompare = 0.9
    /// The preview of a text shows it rendered as Markdown (the tab chosen last).
    var previewMarkdown = false
    /// Size the user gave the preview of a copied cpavif_ image, 0 = not resized yet.
    var floatingWidth = 0.0
    var floatingHeight = 0.0
    var previewLines = 3
    var thumbnailWidth = 400
    var thumbnailHeight = 120
    var sort = SortOrder.recentlyUsed
    var sortReversed = false
    var popupWidth = 760.0
    var popupHeight = 620.0
    var transformers: [Transformer] = []
    var scriptPath = ScriptRunner.defaultPath

    private static let key = "config"

    /// Keys missing in the saved JSON (added by a newer version) keep their defaults.
    static func load() -> Config {
        let defaults = Config()
        guard let saved = UserDefaults.standard.data(forKey: key),
              let savedKeys = try? JSONSerialization.jsonObject(with: saved) as? [String: Any],
              let base = try? JSONEncoder().encode(defaults),
              var merged = try? JSONSerialization.jsonObject(with: base) as? [String: Any]
        else { return defaults }
        merged.merge(savedKeys) { $1 }
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let config = try? JSONDecoder().decode(Config.self, from: data) else { return defaults }
        return config
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}

/// Shared state: configuration, the open history file, and script failures.
@MainActor final class AppModel: ObservableObject {
    @Published var config = Config.load() {
        didSet {
            guard config != oldValue else { return }
            config.save()
            onConfigChange?(oldValue)
        }
    }
    @Published private(set) var store: ItemStore?
    @Published private(set) var databaseError: String?
    @Published private(set) var failures: [TransformFailure] = []
    @Published var hasUnseenFailure = false
    @Published var shortcutWarning: String?

    var onConfigChange: ((_ old: Config) -> Void)?
    var onHistoryChange: (() -> Void)?
    /// A copied "cpavif_..." text was saved as this image.
    var onTokenCopied: ((ClipContent) -> Void)?

    var pipeline: TransformPipeline {
        TransformPipeline(transformers: config.transformers, searchPath: config.scriptPath)
    }

    func openDatabase() {
        do {
            store = try ItemStore(path: config.databasePath, create: !config.databaseCreated)
            config.databaseCreated = true
            databaseError = nil
            applyLimit()
        } catch {
            databaseFailed(error)
        }
        onHistoryChange?()
    }

    /// Moves to another file. The current one stays in use if this fails.
    func switchDatabase(to path: String, copyHistory: Bool) throws {
        let exists = FileManager.default.fileExists(atPath: path)
        let new = try ItemStore(path: path, create: !exists)
        if copyHistory && !exists { try store?.copyAll(to: new) }
        store = new
        databaseError = nil
        config.databasePath = path
        config.databaseCreated = true
        onHistoryChange?()
    }

    func databaseFailed(_ error: Error) {
        store = nil
        databaseError = error.localizedDescription
    }

    func applyLimit() {
        do { try store?.trim(limit: config.itemLimit) } catch { databaseError = error.localizedDescription }
        onHistoryChange?()
    }

    func record(_ failure: TransformFailure, unseen: Bool) {
        failures = Array(([failure] + failures).prefix(50))
        if unseen { hasUnseenFailure = true }
    }
}
