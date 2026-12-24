import Foundation
import Testing
@testable import ClipboardCore

@Suite struct SettingsFileTests {
    private let home = "/Users/somebody"
    private var defaults: SettingsFile {
        SettingsFile(
            database: "/Users/somebody/Library/Application Support/Clipboard/clipboard.sqlite", maxItems: 1000,
            openShortcut: "cmd+`", searchShortcut: "cmd+f", theme: "dark", previewLines: 3,
            thumbnailMaxWidth: 400, thumbnailMaxHeight: 120, scriptPath: "/usr/bin:/bin",
            showSelectedCpavif: false, watchConfig: true, transformers: [])
    }

    private func parse(_ text: String) throws -> SettingsFile {
        try SettingsFile.parse(text, defaults: defaults, home: home)
    }

    private func error(_ text: String) -> String? {
        do { _ = try parse(text) } catch { return error.localizedDescription }
        return nil
    }

    @Test func writesEverythingAndReadsItBack() throws {
        var file = defaults
        file.database = "/Users/somebody/Dropbox/clip #1.sqlite"
        file.maxItems = 0
        file.openShortcut = "ctrl+shift+\""
        file.theme = "light"
        file.showSelectedCpavif = true
        file.watchConfig = false
        // With every character which is written with a backslash.
        var script = Transformer(label: "Trim \"it\" # not a comment \\ \t \r \r\n \n", path: "~/bin/trim.sh")
        script.phase = .copy
        script.include = ["text/*", "image/png"]
        script.timeout = 2.5
        script.enabled = false
        file.transformers = [script, Transformer(label: "", path: "/opt/x.sh")]

        let text = file.render(defaults: defaults, home: home)
        #expect(text.contains("database: \"~/Dropbox/clip #1.sqlite\""))
        #expect(text.contains("# default: \"~/Library/Application Support/Clipboard/clipboard.sqlite\""))
        #expect(text.contains("# values: dark, light, system"))
        #expect(text.contains("    path: \"~/bin/trim.sh\""))

        var read = try parse(text)
        // Scripts get a new identity when read, everything else must be the same.
        #expect(read.transformers.count == 2)
        for index in read.transformers.indices { read.transformers[index].id = file.transformers[index].id }
        #expect(read == file)

        // The file of the defaults names every key, and reads back as the defaults.
        let plain = defaults.render(defaults: defaults, home: home)
        #expect(plain.contains("transformers: []"))
        #expect(try parse(plain) == defaults)
    }

    @Test func missingKeysKeepDefaults() throws {
        let file = try parse("""
            # only two of them
            theme: light   # a comment
            database: ~/x.db

            transformers:
              - path: '~/it''s.sh'
                run: copy
              -
                label: second
            """)
        var expected = defaults
        expected.theme = "light"
        expected.database = "/Users/somebody/x.db"
        #expect(file.transformers.count == 2)
        #expect(file.transformers[0].path == "~/it's.sh" && file.transformers[0].phase == .copy)
        #expect(file.transformers[0].timeout == 5 && file.transformers[0].enabled)
        #expect(file.transformers[1].label == "second")
        expected.transformers = file.transformers
        #expect(file == expected)
        #expect(try parse("") == defaults)
    }

    @Test func saysWhatIsWrongAndWhere() {
        #expect(error("theme: pink") == "line 1: theme must be one of: dark, light, system")
        #expect(error("\npreview_lines: 0") == "line 2: preview_lines must be a number from 1 to 20")
        #expect(error("max_items: -1") == "line 1: max_items must be a number from 0 up")
        #expect(error("colour: red") == "line 1: unknown setting \"colour\"")
        #expect(error("show_selected_cpavif: maybe") == "line 1: show_selected_cpavif must be true or false")
        #expect(error("database: \"~/x") == "line 1: a quote is not closed")
        #expect(error("theme") == "line 1: expected \"name: value\"")
        #expect(error("  theme: dark") == "line 1: this line must not be indented")
        #expect(error("transformers:\n  path: x") == "line 2: a script must start with \"- \"")
        #expect(error("transformers:\n  - run: later") == "line 2: run must be paste or copy")
        for timeout in ["0", "-1", "inf", "nan", "1e19", "1e400", "3601"] {
            #expect(error("transformers:\n  - timeout: \(timeout)")
                == "line 2: timeout must be a number above 0, up to 3600")
        }
        #expect(error("transformers:\n  - colour: red") == "line 2: unknown setting \"colour\" of a script")
    }

    /// Such values came from the settings saved before the limit existed, and crashed the writing.
    @Test func writesATimeoutWhichIsNoUsableNumber() throws {
        for (timeout, written) in [(Double.infinity, 5.0), (.nan, 5), (-2, 5), (1e19, 3600), (2.5, 2.5), (3600, 3600)] {
            var script = Transformer(label: "a", path: "/bin/cat")
            script.timeout = timeout
            var file = defaults
            file.transformers = [script]
            let read = try parse(file.render(defaults: defaults, home: home))
            #expect(read.transformers[0].timeout == written)
        }
    }

    @Test func homeFolder() {
        #expect(SettingsFile.expand("~/a/b", home: home) == "/Users/somebody/a/b")
        #expect(SettingsFile.expand("~", home: home) == home)
        #expect(SettingsFile.expand("~other/a", home: home) == "~other/a")
        #expect(SettingsFile.expand("/tmp/a", home: home) == "/tmp/a")
        #expect(SettingsFile.abbreviate("/Users/somebody/a", home: home) == "~/a")
        #expect(SettingsFile.abbreviate("/Users/somebodyelse/a", home: home) == "/Users/somebodyelse/a")
    }
}
