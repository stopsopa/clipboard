import AppKit
import Carbon.HIToolbox
import ClipboardCore

/// Everything the user can change, and what the windows remember (sizes, sort order, last tab).
/// All of it is saved in UserDefaults as one JSON value. The settings among it are also kept
/// in the settings file (`SettingsFile`, ~/.clipboard/config.yaml), which wins when both differ.
struct Config: Codable, Equatable {
    var databasePath = NSHomeDirectory() + "/Library/Application Support/Clipboard/clipboard.sqlite"
    /// False only until the first history file has been created.
    var databaseCreated = false
    var itemLimit = 1000
    var openShortcut = Shortcut(keyCode: kVK_ANSI_Grave, modifiers: .command)
    var searchShortcut = Shortcut(keyCode: kVK_ANSI_F, modifiers: .command)
    var theme = Theme.dark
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

    /// The part which is kept in the settings file.
    var settingsFile: SettingsFile {
        SettingsFile(
            database: databasePath, maxItems: itemLimit, openShortcut: openShortcut.text,
            searchShortcut: searchShortcut.text, theme: theme.rawValue, previewLines: previewLines,
            thumbnailMaxWidth: thumbnailWidth, thumbnailMaxHeight: thumbnailHeight, scriptPath: scriptPath,
            showSelectedCpavif: previewSelectedTokens, transformers: transformers)
    }

    /// Takes the settings read from the file. Scripts keep their identity by position, so that
    /// a list on screen doesn't lose its selection when only a value has changed.
    mutating func apply(_ file: SettingsFile) throws {
        guard let open = Shortcut(text: file.openShortcut), open.isUsable else {
            throw SettingsFile.ParseError(line: 0, message: "open_shortcut \"\(file.openShortcut)\" is not a usable shortcut")
        }
        guard let search = Shortcut(text: file.searchShortcut), search.isUsable else {
            throw SettingsFile.ParseError(line: 0, message: "search_shortcut \"\(file.searchShortcut)\" is not a usable shortcut")
        }
        databasePath = file.database
        itemLimit = file.maxItems
        openShortcut = open
        searchShortcut = search
        theme = Theme(rawValue: file.theme) ?? theme
        previewLines = file.previewLines
        thumbnailWidth = file.thumbnailMaxWidth
        thumbnailHeight = file.thumbnailMaxHeight
        scriptPath = file.scriptPath
        previewSelectedTokens = file.showSelectedCpavif
        let old = transformers
        transformers = file.transformers.enumerated().map { index, script in
            var script = script
            if index < old.count { script.id = old[index].id }
            return script
        }
    }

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
            writeSettingsFile()
            onConfigChange?(oldValue)
        }
    }

    // MARK: settings file

    /// ~/.clipboard/config.yaml. Another place can be given with the environment variable
    /// CLIPBOARD_CONFIG, for trying things out without touching the real settings.
    static let settingsPath = ProcessInfo.processInfo.environment["CLIPBOARD_CONFIG"]
        ?? NSHomeDirectory() + "/.clipboard/config.yaml"
    /// Why the settings file is not in use: it can't be read, or has an error. While this is
    /// set the file is never written, so the user can fix it.
    @Published private(set) var settingsError: String?
    /// The text of the file as this app last saw it, to notice a change made by somebody else.
    private var settingsText: String?
    private var settingsTimer: Timer?

    init() {
        readSettingsFile()
        // A file watcher would miss editors which replace the file, so the file is looked at
        // again every two seconds; it is a few hundred bytes.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readSettingsFile() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        settingsTimer = timer
    }

    /// Takes over the file when it differs from what was seen last. A missing file is written.
    func readSettingsFile() {
        let path = Self.settingsPath
        guard FileManager.default.fileExists(atPath: path) else {
            settingsError = nil
            settingsText = nil
            writeSettingsFile()
            return
        }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            settingsError = "The settings file can't be read: \(path)"
            return
        }
        guard text != settingsText else { return }
        settingsText = text
        do {
            var new = config
            try new.apply(SettingsFile.parse(text, defaults: Config().settingsFile, home: NSHomeDirectory()))
            settingsError = nil
            let old = config
            config = new
            if old.databasePath != new.databasePath { openDatabase(at: new.databasePath) }
            else if old.itemLimit != new.itemLimit { applyLimit() }
            // Brings back missing keys and the comments, also when no value has changed.
            writeSettingsFile()
        } catch {
            settingsError = "Settings file, \(error.localizedDescription)"
        }
    }

    private func writeSettingsFile() {
        guard settingsError == nil else { return }
        let text = config.settingsFile.render(defaults: Config().settingsFile, home: NSHomeDirectory())
        guard text != settingsText else { return }
        let url = URL(fileURLWithPath: Self.settingsPath)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            settingsText = text
        } catch {
            settingsError = "The settings file can't be written: \(error.localizedDescription)"
        }
    }

    /// The history file named in the settings file. One which doesn't exist is created:
    /// the user wrote that path on purpose.
    private func openDatabase(at path: String) {
        do {
            store = try ItemStore(path: path, create: !FileManager.default.fileExists(atPath: path))
            config.databaseCreated = true
            databaseError = nil
            applyLimit()
        } catch {
            databaseFailed(error)
        }
        onHistoryChange?()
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
