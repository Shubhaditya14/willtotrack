import GRDB

/// GRDB database, migrations, queries and export. The only module that touches SQLite.
public enum WillToTrackStorage {
    /// Placeholder: opens an in-memory database and returns SQLite's version string.
    public static func sqliteVersion() throws -> String {
        let dbQueue = try DatabaseQueue()
        return try dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT sqlite_version()") ?? "unknown"
        }
    }
}
