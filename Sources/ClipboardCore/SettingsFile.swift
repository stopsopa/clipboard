import Foundation

/// The settings of the app as the text of `~/.clipboard/config.yaml`.
///
/// Why a file: the user wants to read, edit, copy and version the settings outside the app.
/// The app writes the file again after every change, always complete: every key is present,
/// and above each one a comment gives its default and its possible values. So the comments
/// are owned by the app, and a comment added by hand is lost at the next write.
///
/// Only a small part of YAML is written and read (no library): `key: value` lines, and one
/// list of maps for the scripts. This file knows nothing about AppKit: shortcuts and the
/// theme are plain texts here, the app checks and converts them.
public struct SettingsFile: Equatable, Sendable {
    /// Path of the history file, absolute. Written with `~` for the home folder.
    public var database: String
    public var maxItems: Int
    public var openShortcut: String
    public var searchShortcut: String
    public var theme: String
    public var previewLines: Int
    public var thumbnailMaxWidth: Int
    public var thumbnailMaxHeight: Int
    public var scriptPath: String
    public var showSelectedCpavif: Bool
    /// Take over changes of this file while the app runs.
    public var watchConfig: Bool
    public var transformers: [Transformer]

    public init(
        database: String, maxItems: Int, openShortcut: String, searchShortcut: String, theme: String,
        previewLines: Int, thumbnailMaxWidth: Int, thumbnailMaxHeight: Int, scriptPath: String,
        showSelectedCpavif: Bool, watchConfig: Bool, transformers: [Transformer]
    ) {
        self.database = database
        self.maxItems = maxItems
        self.openShortcut = openShortcut
        self.searchShortcut = searchShortcut
        self.theme = theme
        self.previewLines = previewLines
        self.thumbnailMaxWidth = thumbnailMaxWidth
        self.thumbnailMaxHeight = thumbnailMaxHeight
        self.scriptPath = scriptPath
        self.showSelectedCpavif = showSelectedCpavif
        self.watchConfig = watchConfig
        self.transformers = transformers
    }

    public struct ParseError: LocalizedError, Equatable {
        public let line: Int
        public let message: String

        /// `line` 0: the error belongs to no single line.
        public init(line: Int, message: String) {
            self.line = line
            self.message = message
        }

        public var errorDescription: String? { line > 0 ? "line \(line): \(message)" : message }
    }

    public static let themes = ["dark", "light", "system"]
    public static let previewLinesRange = 1...20
    public static let thumbnailWidthRange = 40...1200
    public static let thumbnailHeightRange = 20...800
    /// Longest time a script may get, in seconds. A limit is needed at all because a value
    /// without one ("inf", "1e19") cannot be written back as a number and crashed the app.
    public static let maxTimeout = 3600.0

    /// A timeout which can be used and written: a value which is no number or not above 0
    /// becomes the default of a script, one above the limit becomes the limit.
    public static func validTimeout(_ seconds: Double) -> Double {
        guard seconds.isFinite, seconds > 0 else { return Transformer().timeout }
        return min(seconds, maxTimeout)
    }

    // MARK: writing

    /// The whole file. `defaults` are the values named in the comments.
    public func render(defaults: SettingsFile, home: String) -> String {
        let quoted = Self.quoted
        var text = """
            # Settings of Clipboard (https://github.com/stopsopa/clipboard).
            #
            # The app reads this file when it starts, and again right after it was saved while
            # watch_config below is true.
            # The app also writes it: after every change made in its Settings window, and after
            # reading it, to bring back missing keys and these comments. Comments added by hand
            # are lost then. A file with an error is left alone until it is fixed; the error is
            # shown in the Settings window.

            # History file (SQLite). "~" means the home folder. A file which doesn't exist is created.
            # default: \(quoted(Self.abbreviate(defaults.database, home: home)))
            database: \(quoted(Self.abbreviate(database, home: home)))

            # How many items are kept, the least recently used are removed first.
            # default: \(defaults.maxItems)
            # values: 0 = unlimited, or any number above 0
            max_items: \(maxItems)

            # Shortcut which opens and closes the history window, from any app.
            # default: \(quoted(defaults.openShortcut))
            # values: modifiers cmd, opt, ctrl, shift and one key, joined with "+".
            #         Keys: a letter, a digit, a sign, f1 to f12, space, return, tab, delete, escape,
            #         left, right, up, down, or key<number> for the code of any other key.
            #         At least one of cmd, opt, ctrl is needed, except for f1 to f12.
            open_shortcut: \(quoted(openShortcut))

            # Shortcut which shows and hides the search field of the history window.
            # default: \(quoted(defaults.searchShortcut))
            # values: as for open_shortcut
            search_shortcut: \(quoted(searchShortcut))

            # default: \(defaults.theme)
            # values: dark, light, system (system = same as macOS)
            theme: \(theme)

            # Lines of text shown per item in the list.
            # default: \(defaults.previewLines)
            # values: \(Self.previewLinesRange.lowerBound) to \(Self.previewLinesRange.upperBound)
            preview_lines: \(previewLines)

            # Largest size of an image in the list, in points.
            # default: \(defaults.thumbnailMaxWidth)
            # values: \(Self.thumbnailWidthRange.lowerBound) to \(Self.thumbnailWidthRange.upperBound)
            thumbnail_max_width: \(thumbnailMaxWidth)
            # default: \(defaults.thumbnailMaxHeight)
            # values: \(Self.thumbnailHeightRange.lowerBound) to \(Self.thumbnailHeightRange.upperBound)
            thumbnail_max_height: \(thumbnailMaxHeight)

            # PATH given to the scripts below (apps don't get the PATH of a terminal).
            # default: \(quoted(defaults.scriptPath))
            script_path: \(quoted(scriptPath))

            # Experimental: show the image when a cpavif_ text is selected in another app.
            # default: \(defaults.showSelectedCpavif)
            # values: true, false
            show_selected_cpavif: \(showSelectedCpavif)

            # Watch this file and take over its changes while the app runs. With false the file is
            # read only when the app starts, and the watching can be switched on again only in
            # the Settings window (or by starting the app again).
            # default: \(defaults.watchConfig)
            # values: true, false
            watch_config: \(watchConfig)

            # Scripts which change the content, in the order they run. Each one has:
            #   label:    name shown on its switch in the history window
            #   path:     the script, "~" means the home folder
            #   run:      default: paste. values: paste (when pasting), copy (when copying, before saving)
            #   only_for: default: "" (all types). MIME patterns separated with commas, e.g. "text/*, image/png"
            #   except:   default: "" (none). MIME patterns as above, wins over only_for
            #   timeout:  default: 5. Seconds, above 0, up to \(Int(Self.maxTimeout))
            #   enabled:  default: true. values: true, false (the switch in the history window)
            # default: []

            """
        if transformers.isEmpty {
            text += "transformers: []\n"
        } else {
            text += "transformers:\n"
            for script in transformers {
                // Also values from older saved settings, which were not checked, must not trap here.
                let seconds = Self.validTimeout(script.timeout)
                let timeout = seconds == seconds.rounded() ? String(Int(seconds)) : String(seconds)
                text += """
                      - label: \(quoted(script.label))
                        path: \(quoted(Self.abbreviate(script.path, home: home)))
                        run: \(script.phase.rawValue)
                        only_for: \(quoted(script.include.joined(separator: ", ")))
                        except: \(quoted(script.exclude.joined(separator: ", ")))
                        timeout: \(timeout)
                        enabled: \(script.enabled)

                    """
            }
        }
        return text
    }

    // MARK: reading

    /// Reads a file. A key which is missing keeps the value of `defaults`; a key which is not
    /// known, or a value which is not possible, is an error with its line.
    public static func parse(_ text: String, defaults: SettingsFile, home: String) throws -> SettingsFile {
        var file = defaults
        var scripts: [[String: (value: String, line: Int)]] = []
        var hasScripts = false
        var inList = false

        for (index, rawLine) in text.components(separatedBy: "\n").enumerated() {
            let number = index + 1
            let line = try withoutComment(rawLine, line: number)
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let indented = line.first == " " || line.first == "\t"
            var body = line.trimmingCharacters(in: .whitespaces)

            if indented {
                guard inList else { throw ParseError(line: number, message: "this line must not be indented") }
                if body.hasPrefix("-") {
                    scripts.append([:])
                    body = String(body.dropFirst()).trimmingCharacters(in: .whitespaces)
                    if body.isEmpty { continue }
                }
                guard !scripts.isEmpty else {
                    throw ParseError(line: number, message: "a script must start with \"- \"")
                }
                let (key, value) = try pair(body, line: number)
                let entry = (value: try scalar(value, line: number), line: number)
                scripts[scripts.count - 1][key] = entry
                continue
            }

            inList = false
            let (key, value) = try pair(body, line: number)
            if key == "transformers" {
                scripts = []
                hasScripts = true
                guard value.isEmpty || value == "[]" else {
                    throw ParseError(line: number, message: "transformers must be [] or a list below this line")
                }
                inList = value.isEmpty
                continue
            }
            let text = try scalar(value, line: number)
            switch key {
            case "database":
                guard !text.isEmpty else { throw ParseError(line: number, message: "database must not be empty") }
                file.database = expand(text, home: home)
            case "max_items": file.maxItems = try integer(text, key, 0...Int.max, number)
            case "open_shortcut": file.openShortcut = text
            case "search_shortcut": file.searchShortcut = text
            case "theme":
                guard themes.contains(text) else {
                    throw ParseError(line: number, message: "theme must be one of: \(themes.joined(separator: ", "))")
                }
                file.theme = text
            case "preview_lines": file.previewLines = try integer(text, key, previewLinesRange, number)
            case "thumbnail_max_width":
                file.thumbnailMaxWidth = try integer(text, key, thumbnailWidthRange, number)
            case "thumbnail_max_height":
                file.thumbnailMaxHeight = try integer(text, key, thumbnailHeightRange, number)
            case "script_path": file.scriptPath = text
            case "show_selected_cpavif": file.showSelectedCpavif = try boolean(text, key, number)
            case "watch_config": file.watchConfig = try boolean(text, key, number)
            default: throw ParseError(line: number, message: "unknown setting \"\(key)\"")
            }
        }

        if hasScripts {
            file.transformers = try scripts.map { try transformer($0, home: home) }
        }
        return file
    }

    private static func transformer(
        _ values: [String: (value: String, line: Int)], home: String
    ) throws -> Transformer {
        var script = Transformer()
        for (key, entry) in values {
            let (text, line) = entry
            switch key {
            case "label": script.label = text
            // Kept with "~", as the Settings window shows it; the runner resolves it.
            case "path": script.path = abbreviate(text, home: home)
            case "run":
                guard let phase = TransformPhase(rawValue: text) else {
                    throw ParseError(line: line, message: "run must be paste or copy")
                }
                script.phase = phase
            case "only_for": script.include = MimeRule.parse(text)
            case "except": script.exclude = MimeRule.parse(text)
            case "timeout":
                // "inf" and "nan" are numbers for Double, the comparisons refuse both.
                guard let seconds = Double(text), seconds > 0, seconds <= maxTimeout else {
                    throw ParseError(
                        line: line, message: "timeout must be a number above 0, up to \(Int(maxTimeout))")
                }
                script.timeout = seconds
            case "enabled": script.enabled = try boolean(text, key, line)
            default: throw ParseError(line: line, message: "unknown setting \"\(key)\" of a script")
            }
        }
        return script
    }

    private static func integer(_ text: String, _ key: String, _ range: ClosedRange<Int>, _ line: Int) throws -> Int {
        guard let value = Int(text), range.contains(value) else {
            let limits = range.upperBound == Int.max
                ? "a number from \(range.lowerBound) up" : "a number from \(range.lowerBound) to \(range.upperBound)"
            throw ParseError(line: line, message: "\(key) must be \(limits)")
        }
        return value
    }

    private static func boolean(_ text: String, _ key: String, _ line: Int) throws -> Bool {
        switch text.lowercased() {
        case "true", "yes", "on": return true
        case "false", "no", "off": return false
        default: throw ParseError(line: line, message: "\(key) must be true or false")
        }
    }

    /// Splits `key: value`. The value may be empty.
    private static func pair(_ body: String, line: Int) throws -> (String, String) {
        guard let colon = body.firstIndex(of: ":") else {
            throw ParseError(line: line, message: "expected \"name: value\"")
        }
        let key = body[..<colon].trimmingCharacters(in: .whitespaces)
        let value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, !key.contains(" ") else {
            throw ParseError(line: line, message: "expected \"name: value\"")
        }
        return (key, value)
    }

    /// Cuts a `#` comment, which starts the line or follows a space, outside of quotes.
    private static func withoutComment(_ line: String, line number: Int) throws -> String {
        var quote: Character?
        var previous: Character = " "
        var escaped = false
        for index in line.indices {
            let character = line[index]
            if let open = quote {
                if escaped { escaped = false }
                else if character == "\\" && open == "\"" { escaped = true }
                else if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                // A quote opens a text only at the start of a value, not inside a plain word.
                if previous == " " || previous == ":" || previous == "\t" { quote = character }
            } else if character == "#" && (previous == " " || previous == "\t") {
                return String(line[..<index])
            }
            previous = character
        }
        if quote != nil { throw ParseError(line: number, message: "a quote is not closed") }
        return line.hasSuffix("\r") ? String(line.dropLast()) : line
    }

    /// The text of a value: in double quotes (with \\ \" \n \t \r), in single quotes, or plain.
    private static func scalar(_ value: String, line: Int) throws -> String {
        if value.hasPrefix("\"") {
            guard value.count >= 2, value.hasSuffix("\"") else {
                throw ParseError(line: line, message: "text after the closing quote")
            }
            var result = "", escaped = false
            for character in value.dropFirst().dropLast() {
                if escaped {
                    switch character {
                    case "n": result.append("\n")
                    case "t": result.append("\t")
                    case "r": result.append("\r")
                    case "\\", "\"", "/": result.append(character)
                    default: throw ParseError(line: line, message: "unknown escape \\\(character)")
                    }
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    throw ParseError(line: line, message: "text after the closing quote")
                } else {
                    result.append(character)
                }
            }
            if escaped { throw ParseError(line: line, message: "a quote is not closed") }
            return result
        }
        if value.hasPrefix("'") {
            guard value.count >= 2, value.hasSuffix("'") else {
                throw ParseError(line: line, message: "text after the closing quote")
            }
            return value.dropFirst().dropLast().replacingOccurrences(of: "''", with: "'")
        }
        return value
    }

    static func quoted(_ text: String) -> String {
        var result = "\""
        for character in text {
            switch character {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            // Also the pair "\r\n", which is one character for Swift.
            case "\r": result += "\\r"
            case "\r\n": result += "\\r\\n"
            default: result.append(character)
            }
        }
        return result + "\""
    }

    // MARK: home folder

    /// `~` and `~/...` become the home folder, other paths stay as they are.
    public static func expand(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }

    public static func abbreviate(_ path: String, home: String) -> String {
        if path == home { return "~" }
        if !home.isEmpty, path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
