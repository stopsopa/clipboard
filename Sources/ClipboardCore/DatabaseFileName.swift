import Foundation

/// Keeps the name of a history file sane: exactly one database extension.
/// The macOS save panel adds an extension on its own, also to a name that already has one,
/// which used to produce names such as "clipboard.sqlite.sqlite".
public enum DatabaseFileName {
    /// The first one is the default.
    public static let extensions = ["sqlite", "sqlite3", "db"]

    /// "a" -> "a.sqlite", "a.sqlite.sqlite" -> "a.sqlite", "a.db.sqlite" -> "a.db"
    /// (the extension typed by the user wins over the added one).
    public static func normalize(_ url: URL) -> URL {
        var base = url
        var chosen = extensions[0]
        while extensions.contains(base.pathExtension.lowercased()) {
            chosen = base.pathExtension
            base = base.deletingPathExtension()
        }
        return base.appendingPathExtension(chosen)
    }
}
