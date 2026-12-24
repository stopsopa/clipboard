import Foundation
import GRDB

public enum StoreError: LocalizedError {
    case fileMissing(String)
    case foreignDatabase(String)
    /// `file` (the history file `path` or a file SQLite keeps next to it) has the permissions
    /// `mode`, which let other users of this computer read or change it.
    case unsafePermissions(path: String, file: String, mode: Int)

    public var errorDescription: String? {
        switch self {
        case .fileMissing(let path): "Database file not found: \(path)"
        case .foreignDatabase(let path): "This SQLite file belongs to another app: \(path)"
        case .unsafePermissions(_, let file, let mode):
            "Other users of this computer can open the history file (permissions "
                + "\(String(mode, radix: 8)), needed \(String(DatabasePermissions.required, radix: 8))): \(file)"
        }
    }
}

/*
 The permissions of the history file.

 The history holds everything that was copied, passwords and tokens among it, so only its
 owner may read it. The app creates the file with 600, but a file can arrive with other
 permissions: one made by another tool, restored from a backup, copied from another computer,
 or changed by hand. Such a file is not opened at all (`Database.open` asks `check` first):
 opening it without a word would leave the history readable, and changing the permissions
 without a word would hide from the user that the file had been open to others.
 The app shows what is wrong and how to fix it (DatabasePermissionsWindow.swift).

 Checked are the file itself and the files SQLite keeps next to it while it works, because
 they hold parts of the same content.

 Limit: a volume without permissions (exFAT, most network shares) reports the same mode for
 every file and ignores chmod, so a history file there is always refused.
 */
public enum DatabasePermissions {
    /// What the history file must have: its owner reads and writes, nobody else anything.
    public static let required = 0o600

    /// The history file and the files of SQLite next to it which exist now.
    public static func files(of path: String) -> [String] {
        [path, path + "-journal", path + "-wal", path + "-shm"].filter {
            FileManager.default.fileExists(atPath: $0)
        }
    }

    /// The permissions of a file, nil when it can't be asked.
    public static func mode(of file: String) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: file))?[.posixPermissions] as? Int
    }

    /// Throws `StoreError.unsafePermissions` for the first file which the group or other
    /// users may read, write or run.
    public static func check(_ path: String) throws {
        for file in files(of: path) {
            if let mode = mode(of: file), mode & 0o077 != 0 {
                throw StoreError.unsafePermissions(path: path, file: file, mode: mode)
            }
        }
    }

    /// Gives all the files the needed permissions. Throws when one of them can't be changed.
    public static func fix(_ path: String) throws {
        for file in files(of: path) {
            try FileManager.default.setAttributes([.posixPermissions: required], ofItemAtPath: file)
        }
    }

    /// The command for a terminal which does the same as `fix`.
    public static func command(for path: String) -> String {
        let existing = files(of: path)
        let quoted = (existing.isEmpty ? [path] : existing).map {
            "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        return "chmod \(String(required, radix: 8)) " + quoted.joined(separator: " ")
    }
}

enum Database {
    /// Opens a history file. Without `create`, a missing file is an error, so that an
    /// unmounted disk never results in a silently empty history.
    static func open(path: String, create: Bool) throws -> DatabaseQueue {
        let files = FileManager.default
        let exists = files.fileExists(atPath: path)
        if exists {
            // Before anything is read: a file which others can open is refused.
            try DatabasePermissions.check(path)
        } else {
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
