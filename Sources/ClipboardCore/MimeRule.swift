import Foundation

/// Decides whether a transformer applies to a MIME type.
/// Patterns are globs such as `text/*` or `image/png`. An empty include list means
/// "everything", and exclude always wins.
public enum MimeRule {
    public static func matches(_ mime: String, include: [String], exclude: [String]) -> Bool {
        if exclude.contains(where: { glob($0, mime) }) { return false }
        return include.isEmpty || include.contains { glob($0, mime) }
    }

    /// Parses what the user types in Settings: patterns separated by commas or whitespace.
    public static func parse(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: ",;").union(.whitespacesAndNewlines))
            .filter { !$0.isEmpty }
    }

    private static func glob(_ pattern: String, _ mime: String) -> Bool {
        fnmatch(pattern.lowercased(), mime.lowercased(), 0) == 0
    }
}
