import CryptoKit
import Foundation
import GRDB

public enum SortOrder: String, CaseIterable, Codable, Sendable {
    case recentlyUsed, newest, mostPasted, alphabetical

    public var label: String {
        switch self {
        case .recentlyUsed: "Most Recently Used"
        case .newest: "New Items on Top"
        case .mostPasted: "Most Often Pasted"
        case .alphabetical: "Alphabetical"
        }
    }
}

/// Which kinds of items the history shows.
public enum TypeFilter: String, CaseIterable, Codable, Sendable {
    case all, textOnly, withoutText

    public var label: String {
        switch self {
        case .all: "All Items"
        case .textOnly: "Text Only"
        case .withoutText: "Without Text"
        }
    }
}

/// A list row. Holds only the beginning of long texts and never image data.
public struct ItemSummary: Equatable, Sendable, Identifiable {
    public let id: Int64
    public let mime: String
    public let textStart: String?
    public let width: Int?
    public let height: Int?
    public let sourceApp: String?
    public let transformError: String?
    /// Together with `id` identifies an item for good: SQLite gives ids of deleted items again.
    public let createdAt: Int64
    public let byteSize: Int
    /// Set for a version of an image: the item it was made from.
    public let parentID: Int64?
    /// How many versions this item has.
    public let versionCount: Int

    public var isImage: Bool { mime.hasPrefix("image/") }
    /// Set for a colour picked from the screen (see ColorFormats.swift).
    public var color: ColorValue? { mime == ColorValue.mime ? textStart.flatMap(ColorValue.init(hex:)) : nil }
}

/// The clipboard history in one SQLite file. Safe to use from any thread.
public final class ItemStore: Sendable {
    public let path: String
    private let queue: DatabaseQueue
    private let now: @Sendable () -> Int64

    public init(
        path: String, create: Bool,
        now: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) throws {
        self.path = path
        self.now = now
        queue = try Database.open(path: path, create: create)
    }

    /// Saves content, or moves the identical existing item to the top. Then removes the
    /// least recently used items above `limit` (0 = unlimited). Versions are not counted and
    /// leave together with their image.
    @discardableResult
    public func add(
        _ content: ClipContent, sourceApp: String?, transformError: String? = nil, limit: Int
    ) throws -> Int64 {
        let time = now()
        return try queue.write { db in
            let id = try Int64.fetchOne(db, sql: """
                INSERT INTO items (mime, text, data, hash, byte_size, width, height,
                                   source_app, created_at, last_used_at, transform_error)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(hash) DO UPDATE SET
                  last_used_at = excluded.last_used_at,
                  source_app = excluded.source_app,
                  transform_error = excluded.transform_error
                RETURNING id
                """, arguments: [
                    content.mime, content.text, content.isText ? nil : content.data,
                    Self.hash(content), content.data.count, content.width, content.height,
                    sourceApp, time, time, transformError,
                ])!
            try Self.trim(db, limit: limit)
            return id
        }
    }

    public func trim(limit: Int) throws {
        try queue.write { try Self.trim($0, limit: limit) }
    }

    private static let summaryColumns = """
        id, mime, substr(text, 1, 4000) AS start, width, height, source_app, transform_error, created_at,
        byte_size, parent_id, (SELECT count(*) FROM items v WHERE v.parent_id = items.id) AS versions
        """

    private static func summary(_ row: Row) -> ItemSummary {
        ItemSummary(
            id: row["id"], mime: row["mime"], textStart: row["start"],
            width: row["width"], height: row["height"],
            sourceApp: row["source_app"], transformError: row["transform_error"],
            createdAt: row["created_at"], byteSize: row["byte_size"],
            parentID: row["parent_id"], versionCount: row["versions"])
    }

    /// The condition of `list` and `count(search:type:)`: what is searched for and which kinds.
    private static func filter(search: String, type: TypeFilter) -> String {
        var filter = search.isEmpty ? "" : "AND text IS NOT NULL AND contains_text(text, ?)"
        switch type {
        case .all: break
        case .textOnly: filter += " AND text IS NOT NULL"
        case .withoutText: filter += " AND text IS NULL"
        }
        return filter
    }

    /// How many items `list` has for this search and these kinds, without its `limit`.
    public func count(search: String, type: TypeFilter = .all) throws -> Int {
        try queue.read { db in
            try Int.fetchOne(db, sql: """
                SELECT count(*) FROM items WHERE parent_id IS NULL \(Self.filter(search: search, type: type))
                """, arguments: search.isEmpty ? [] : [search]) ?? 0
        }
    }

    /// The history without versions of images, those come from `versions(of:)`.
    /// `limit` gives only the first items of the order (nil = all): the window shows the
    /// history in pieces, so that a history without a limit of items doesn't have to be read
    /// as a whole every time the window opens.
    public func list(
        sort: SortOrder, reversed: Bool = false, search: String = "", type: TypeFilter = .all,
        limit: Int? = nil
    ) throws -> [ItemSummary] {
        let down = reversed ? "ASC" : "DESC"
        let up = reversed ? "DESC" : "ASC"
        let order = switch sort {
        case .recentlyUsed: "last_used_at \(down), id \(down)"
        case .newest: "created_at \(down), id \(down)"
        case .mostPasted: "paste_count \(down), last_used_at \(down), id \(down)"
        case .alphabetical:
            // Images have no text, so they always go last.
            "text IS NULL, substr(text, 1, 200) COLLATE "
                + DatabaseCollation.localizedCaseInsensitiveCompare.name + " \(up), id \(up)"
        }
        let filter = Self.filter(search: search, type: type)
        // SQLite reads a negative limit as "no limit".
        let rows = limit.map { max(0, $0) } ?? -1
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT \(Self.summaryColumns) FROM items WHERE parent_id IS NULL \(filter) ORDER BY \(order)
                LIMIT \(rows)
                """, arguments: search.isEmpty ? [] : [search]
            ).map(Self.summary)
        }
    }

    /// Versions of an image saved by the editor, newest first.
    public func versions(of parent: Int64) throws -> [ItemSummary] {
        try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT \(Self.summaryColumns) FROM items WHERE parent_id = ? ORDER BY created_at DESC, id DESC
                """, arguments: [parent]
            ).map(Self.summary)
        }
    }

    /// Saves an edited image under `parent`, which must be a top-level item. Both move to
    /// the top of "most recently used".
    @discardableResult
    public func addVersion(_ image: ClipContent, parent: Int64) throws -> Int64 {
        let time = now()
        return try queue.write { db in
            let id = try Int64.fetchOne(db, sql: """
                INSERT INTO items (mime, data, hash, byte_size, width, height,
                                   created_at, last_used_at, parent_id)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(hash) DO UPDATE SET last_used_at = excluded.last_used_at
                RETURNING id
                """, arguments: [
                    image.mime, image.data, Self.hash(image, parent: parent), image.data.count,
                    image.width, image.height, time, time, parent,
                ])!
            try db.execute(sql: "UPDATE items SET last_used_at = ? WHERE id = ?", arguments: [time, parent])
            return id
        }
    }

    /// Remembers that the "cpavif_..." text holding the file `avif` was made from item `id`.
    public func rememberToken(avif: Data, item id: Int64) throws {
        try queue.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO tokens (hash, item_id) VALUES (?, ?)",
                arguments: [Self.hash(of: avif), id])
        }
    }

    /// For an image which arrived as "cpavif_..." text: finds the item (or version) the text
    /// was made from, or one with exactly the same file, and moves it to the top instead of
    /// saving the image a second time. Returns nil when there is no such item.
    public func useExisting(tokenImage image: ClipContent) throws -> Int64? {
        let time = now()
        return try queue.write { db in
            let known = try Int64.fetchOne(
                db, sql: "SELECT item_id FROM tokens WHERE hash = ?", arguments: [Self.hash(of: image.data)])
            // Texts made before the table existed, and versions: compare the files themselves.
            let found = try known ?? Int64.fetchOne(db, sql: """
                SELECT id FROM items WHERE data IS NOT NULL AND byte_size = ? AND data = ?
                ORDER BY parent_id IS NOT NULL, id LIMIT 1
                """, arguments: [image.data.count, image.data])
            guard let found else { return nil }
            try db.execute(sql: """
                UPDATE items SET last_used_at = ?
                WHERE id = ? OR id = (SELECT parent_id FROM items WHERE id = ?)
                """, arguments: [time, found, found])
            return found
        }
    }

    public func content(id: Int64) throws -> ClipContent? {
        try queue.read { db in
            guard let row = try Row.fetchOne(
                db, sql: "SELECT mime, text, data, width, height FROM items WHERE id = ?",
                arguments: [id]) else { return nil }
            let text: String? = row["text"]
            return ClipContent(
                mime: row["mime"], data: text.map { Data($0.utf8) } ?? row["data"] ?? Data(),
                width: row["width"], height: row["height"])
        }
    }

    public func markPasted(id: Int64) throws {
        let time = now()
        try queue.write { db in
            try db.execute(
                sql: "UPDATE items SET last_used_at = ?, paste_count = paste_count + 1 WHERE id = ?",
                arguments: [time, id])
            // A pasted version takes the image it belongs to to the top with it.
            try db.execute(
                sql: "UPDATE items SET last_used_at = ? WHERE id = (SELECT parent_id FROM items WHERE id = ?)",
                arguments: [time, id])
        }
    }

    public func delete(id: Int64) throws {
        try queue.write { try $0.execute(sql: "DELETE FROM items WHERE id = ?", arguments: [id]) }
    }

    public func count() throws -> Int {
        try queue.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM items WHERE parent_id IS NULL") ?? 0 }
    }

    /// Replaces the contents of `other` with this history.
    public func copyAll(to other: ItemStore) throws {
        try queue.backup(to: other.queue)
    }

    private static func trim(_ db: GRDB.Database, limit: Int) throws {
        guard limit > 0 else { return }
        try db.execute(sql: """
            DELETE FROM items WHERE id IN (
              SELECT id FROM items WHERE parent_id IS NULL
              ORDER BY last_used_at DESC, id DESC LIMIT -1 OFFSET ?)
            """, arguments: [limit])
    }

    /// Versions include their parent, so a version may equal another item or version.
    private static func hash(_ content: ClipContent, parent: Int64? = nil) -> String {
        var hasher = SHA256()
        if let parent { hasher.update(data: Data("version of \(parent)\u{0}".utf8)) }
        hasher.update(data: Data(content.mime.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: content.data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func hash(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
