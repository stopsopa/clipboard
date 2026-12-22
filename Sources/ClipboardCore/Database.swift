import Foundation
import GRDB

public enum StoreError: LocalizedError {
    case fileMissing(String)
    case foreignDatabase(String)

    public var errorDescription: String? {
        switch self {
        case .fileMissing(let path): "Database file not found: \(path)"
        case .foreignDatabase(let path): "This SQLite file belongs to another app: \(path)"
        }
    }
}

enum Database {
    /// Opens a history file. Without `create`, a missing file is an error, so that an
    /// unmounted disk never results in a silently empty history.
    static func open(path: String, create: Bool) throws -> DatabaseQueue {
        let files = FileManager.default
        let exists = files.fileExists(atPath: path)
        if !exists {
            guard create else { throw StoreError.fileMissing(path) }
            try files.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true)
            // Created up front so the history is never readable by other users.
            guard files.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
            else { throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: path]) }
        }

        var config = Configuration()
        config.busyMode = .timeout(5)
        config.prepareDatabase { db in
            // Overwrites deleted items, so that a removed password is really gone from the file.
            try db.execute(sql: "PRAGMA secure_delete = ON")
            db.add(function: containsText)
        }
        // DatabaseQueue keeps SQLite's rollback journal, so the history is a single file.
        let queue = try DatabaseQueue(path: path, configuration: config)

        let foreign = try queue.read { db in
            let tables = try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
                """)
            return !tables.isEmpty && !(tables.contains("items") && tables.contains("grdb_migrations"))
        }
        if foreign { throw StoreError.foreignDatabase(path) }

        try migrator.migrate(queue)
        return queue
    }

    /// SQLite's LIKE ignores case for ASCII only, so matching is done in Swift.
    private static let containsText = DatabaseFunction(
        "contains_text", argumentCount: 2, pure: true
    ) { values in
        guard let text = String.fromDatabaseValue(values[0]),
              let query = String.fromDatabaseValue(values[1]) else { return false }
        return text.range(of: query, options: .caseInsensitive) != nil
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE items (
                  id INTEGER PRIMARY KEY,
                  mime TEXT NOT NULL,
                  text TEXT,
                  data BLOB,
                  hash TEXT NOT NULL UNIQUE,
                  byte_size INTEGER NOT NULL,
                  width INTEGER,
                  height INTEGER,
                  source_app TEXT,
                  created_at INTEGER NOT NULL,
                  last_used_at INTEGER NOT NULL,
                  paste_count INTEGER NOT NULL DEFAULT 0,
                  transform_error TEXT,
                  CHECK ((text IS NULL) <> (data IS NULL))
                );
                CREATE INDEX items_last_used_at ON items(last_used_at);
                CREATE INDEX items_created_at ON items(created_at);
                CREATE INDEX items_paste_count ON items(paste_count);
                """)
        }
        // Versions of an image saved by the editor point to the image they were made from.
        migrator.registerMigration("v2") { db in
            try db.execute(sql: """
                ALTER TABLE items ADD COLUMN parent_id INTEGER REFERENCES items(id) ON DELETE CASCADE;
                CREATE INDEX items_parent_id ON items(parent_id);
                """)
        }
        // Which item a "cpavif_..." text was made from, by the hash of the AVIF file in the text.
        // Copying that text later finds the item again, also when the image had to be converted
        // to AVIF for the text, so that its bytes differ from the stored ones.
        migrator.registerMigration("v3") { db in
            try db.execute(sql: """
                CREATE TABLE tokens (
                  hash TEXT PRIMARY KEY,
                  item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE
                );
                CREATE INDEX tokens_item_id ON tokens(item_id);
                """)
        }
        return migrator
    }
}
