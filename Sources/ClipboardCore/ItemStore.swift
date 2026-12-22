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

    public var isImage: Bool { mime.hasPrefix("image/") }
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
    /// least recently used items above `limit` (0 = unlimited).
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

    public func list(sort: SortOrder, reversed: Bool = false, search: String = "") throws -> [ItemSummary] {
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
        let filter = search.isEmpty ? "" : "WHERE text IS NOT NULL AND contains_text(text, ?)"
        return try queue.read { db in
            try Row.fetchAll(db, sql: """
                SELECT id, mime, substr(text, 1, 4000) AS start, width, height, source_app, transform_error,
                       created_at
                FROM items \(filter) ORDER BY \(order)
                """, arguments: search.isEmpty ? [] : [search]
            ).map { row in
                ItemSummary(
                    id: row["id"], mime: row["mime"], textStart: row["start"],
                    width: row["width"], height: row["height"],
                    sourceApp: row["source_app"], transformError: row["transform_error"],
                    createdAt: row["created_at"])
            }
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
        }
    }

    public func delete(id: Int64) throws {
        try queue.write { try $0.execute(sql: "DELETE FROM items WHERE id = ?", arguments: [id]) }
    }

    public func count() throws -> Int {
        try queue.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM items") ?? 0 }
    }

    /// Replaces the contents of `other` with this history.
    public func copyAll(to other: ItemStore) throws {
        try queue.backup(to: other.queue)
    }

    private static func trim(_ db: GRDB.Database, limit: Int) throws {
        guard limit > 0 else { return }
        try db.execute(sql: """
            DELETE FROM items WHERE id IN (
              SELECT id FROM items ORDER BY last_used_at DESC, id DESC LIMIT -1 OFFSET ?)
            """, arguments: [limit])
    }

    private static func hash(_ content: ClipContent) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(content.mime.utf8))
        hasher.update(data: Data([0]))
        hasher.update(data: content.data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
