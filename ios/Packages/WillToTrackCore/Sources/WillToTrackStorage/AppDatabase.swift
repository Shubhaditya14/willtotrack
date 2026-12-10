import Foundation
import GRDB
import WillToTrackModels

/// The app's SQLite database. The only type that touches GRDB directly; targets use its methods.
public struct AppDatabase: Sendable {
    let writer: any DatabaseWriter

    /// Wraps an open connection and applies every pending migration.
    init(_ writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// The on-device database in the App Group container:
    /// `<group container>/Database/willtotrack.sqlite`.
    public static func openShared() throws -> AppDatabase {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: AppGroup.identifier)
        else { throw AppDatabaseError.appGroupUnavailable(AppGroup.identifier) }
        let folder = container.appending(path: "Database", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var config = Configuration()
        // The file lives in a shared container: iOS kills a suspended app that still holds a
        // SQLite lock there (0xdead10cc). The app posts suspend()/resume() on scene changes.
        config.observesSuspensionNotifications = true
        let pool = try DatabasePool(
            path: folder.appending(path: "willtotrack.sqlite").path(percentEncoded: false),
            configuration: config)
        return try AppDatabase(pool)
    }

    /// A throwaway database for tests and SwiftUI previews.
    public static func inMemory() throws -> AppDatabase {
        try AppDatabase(DatabaseQueue())
    }

    /// Call when the app goes to the background / becomes active again.
    public static func suspend() {
        NotificationCenter.default.post(name: Database.suspendNotification, object: nil)
    }

    public static func resume() {
        NotificationCenter.default.post(name: Database.resumeNotification, object: nil)
    }

    /// True for the errors a suspended database throws ("Database is suspended", "interrupted").
    /// The interrupted transaction was rolled back; retry after `resume()`.
    public static func isSuspensionError(_ error: any Error) -> Bool {
        guard let error = error as? DatabaseError else { return false }
        return error.resultCode == .SQLITE_INTERRUPT || error.resultCode == .SQLITE_ABORT
    }

    // MARK: Migrations — append only. Never edit a migration that has run on my phone.

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "app_meta") { t in
                t.primaryKey("key", .text)
                t.column("value", .text).notNull()
            }
            try db.create(table: "exercise") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("category", .text).notNull()
                t.column("equipment", .text).notNull()
                t.column("primary_muscles", .jsonText).notNull()
                t.column("secondary_muscles", .jsonText).notNull()
                t.column("level", .text)
                t.column("mechanic", .text)
                t.column("force", .text)
                t.column("instructions", .jsonText).notNull()
                t.column("demo_kind", .text).notNull()
                t.column("demo_files", .jsonText).notNull()
                t.column("demo_ref", .text)
                t.column("thumbnail", .text)
                t.column("attribution", .text)
                t.column("source", .text).notNull()
                t.column("source_id", .text)
                t.column("is_custom", .boolean).notNull().defaults(to: false)
                t.column("user_edited", .boolean).notNull().defaults(to: false)
                t.column("archived", .boolean).notNull().defaults(to: false)
            }
            try db.create(index: "exercise_on_name", on: "exercise", columns: ["name"])
        }
        migrator.registerMigration("v2_exercise_aliases") { db in
            try db.alter(table: "exercise") { t in
                t.add(column: "aliases", .jsonText).notNull().defaults(to: "[]")
            }
        }
        return migrator
    }
}

public enum AppDatabaseError: Error, CustomStringConvertible {
    case appGroupUnavailable(String)

    public var description: String {
        switch self {
        case .appGroupUnavailable(let id):
            "App Group \(id) is unavailable — check the target's App Groups capability."
        }
    }
}

// MARK: - app_meta (small key/value settings)

extension AppDatabase {
    func meta(_ key: String, _ db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT value FROM app_meta WHERE key = ?", arguments: [key])
    }

    func setMeta(_ key: String, _ value: String, _ db: Database) throws {
        try db.execute(
            sql: "INSERT INTO app_meta (key, value) VALUES (?, ?) "
                + "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            arguments: [key, value])
    }
}
