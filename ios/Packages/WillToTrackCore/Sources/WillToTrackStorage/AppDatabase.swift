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
        guard let container = appGroupContainer else {
            throw AppDatabaseError.appGroupUnavailable(AppGroup.identifier)
        }
        return try open(inGroupContainer: container)
    }

    /// The App Group container folder, or nil if the entitlement is missing.
    public static var appGroupContainer: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)
    }

    /// Where the database file lives inside a group container.
    public static func databaseURL(inGroupContainer container: URL) -> URL {
        container.appending(path: "Database", directoryHint: .isDirectory)
            .appending(path: "willtotrack.sqlite")
    }

    /// `observesSuspension` is false only in tests: suspension notifications are process-wide,
    /// so a parallel test that suspends would otherwise interrupt this one.
    static func open(inGroupContainer container: URL, observesSuspension: Bool = true) throws -> AppDatabase {
        let url = databaseURL(inGroupContainer: container)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        // The file lives in a shared container: iOS kills a suspended app that still holds a
        // SQLite lock there (0xdead10cc). The app posts suspend()/resume() on scene changes.
        config.observesSuspensionNotifications = observesSuspension
        // GRDB enables `PRAGMA foreign_keys` by default; stated here because the schema relies on it.
        config.foreignKeysEnabled = true
        return try AppDatabase(DatabasePool(path: url.path(percentEncoded: false), configuration: config))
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
        // Phase 2 ran before Phase 1B: the remaining docs/DATA_MODEL.md tables, added in one
        // additive migration. Ids are UUID strings (rows may be created on the Watch); dates are
        // UTC (GRDB "YYYY-MM-DD HH:MM:SS.SSS") with the local time zone stored alongside.
        migrator.registerMigration("v3_phase1b_tables") { db in
            try db.create(table: "routine") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("notes", .text)
                t.column("created_at", .datetime).notNull()
                t.column("updated_at", .datetime).notNull()
            }
            try db.create(table: "routine_item") { t in
                t.primaryKey("id", .text)
                t.column("routine_id", .text).notNull()
                    .references("routine", onDelete: .cascade)
                t.column("exercise_id", .text).notNull().indexed()
                    .references("exercise", onDelete: .restrict)
                t.column("position", .integer).notNull()
                t.column("target_sets", .integer).check { $0 > 0 }
                t.column("rep_min", .integer).check { $0 > 0 }
                t.column("rep_max", .integer).check { $0 > 0 }
                t.column("notes", .text)
                t.check(sql: "rep_min IS NULL OR rep_max IS NULL OR rep_min <= rep_max")
            }
            try db.create(index: "routine_item_on_routine_position", on: "routine_item",
                          columns: ["routine_id", "position"])

            try db.create(table: "workout_session") { t in
                t.primaryKey("id", .text)
                t.column("started_at", .datetime).notNull().indexed()
                t.column("ended_at", .datetime)
                t.column("time_zone", .text).notNull()
                t.column("routine_id", .text).indexed()
                    .references("routine", onDelete: .setNull)
                t.column("session_rpe", .double).check { $0 >= 0 && $0 <= 10 }  // CR-10
                t.column("hk_workout_uuid", .text)
                t.column("notes", .text)
            }
            try db.create(table: "set_log") { t in
                t.primaryKey("id", .text)
                t.column("session_id", .text).notNull()
                    .references("workout_session", onDelete: .cascade)
                t.column("exercise_id", .text).notNull()
                    .references("exercise", onDelete: .restrict)
                t.column("position", .integer).notNull()
                t.column("set_type", .text).notNull()
                    .check(sql: "set_type IN ('warmup', 'working', 'drop', 'failure')")
                t.column("reps", .integer).check { $0 >= 0 }
                t.column("weight_kg", .double)
                t.column("rpe", .double).check { $0 >= 6 && $0 <= 10 }
                t.column("rir", .integer).check { $0 >= 0 }
                t.column("started_at", .datetime)   // null when only "Done" was tapped
                t.column("ended_at", .datetime)
                t.column("notes", .text)
            }
            try db.create(index: "set_log_on_session_position", on: "set_log",
                          columns: ["session_id", "position"])
            try db.create(index: "set_log_on_exercise_ended_at", on: "set_log",
                          columns: ["exercise_id", "ended_at"])
            try db.create(index: "set_log_on_ended_at", on: "set_log", columns: ["ended_at"])

            try db.create(table: "set_metrics") { t in
                t.primaryKey("set_id", .text)
                    .references("set_log", onDelete: .cascade)
                t.column("hr_rise", .double)
                t.column("hr_cost", .double)
                t.column("hrr60", .double)
                t.column("drift", .double)
                t.column("computed_at", .datetime).notNull()
                t.column("algo_version", .integer).notNull()
            }
            try db.create(table: "cardio_template") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("structure", .jsonText).notNull()
                t.column("created_at", .datetime).notNull()
                t.column("updated_at", .datetime).notNull()
            }
            try db.create(table: "daily_metrics") { t in
                t.primaryKey("date", .text)         // local calendar date "YYYY-MM-DD"
                t.column("rhr", .double)
                t.column("rhr_baseline", .double)
                t.column("hrv_ln", .double)
                t.column("hrv_baseline", .double)
                t.column("hrv_baseline_sd", .double)
                t.column("strain", .double)
                t.column("srpe_load", .double)
                t.column("fitness", .double)
                t.column("fatigue", .double)
                t.column("form", .double)
                t.column("recovery", .double)
                t.column("recovery_components", .jsonText)
                t.column("sleep_minutes", .double)
                t.column("computed_at", .datetime).notNull()
                t.column("algo_version", .integer).notNull()
            }
            try db.create(table: "journal_item") { t in
                t.primaryKey("id", .text)
                t.column("name", .text).notNull()
                t.column("kind", .text).notNull()
                    .check(sql: "kind IN ('bool', 'time', 'amount', 'rating', 'note')")
                t.column("unit", .text)
                t.column("active", .boolean).notNull().defaults(to: true)
                t.column("position", .integer).notNull()
            }
            try db.create(table: "journal_entry") { t in
                t.column("date", .text).notNull()   // local calendar date "YYYY-MM-DD"
                t.column("item_id", .text).notNull().indexed()
                    .references("journal_item", onDelete: .restrict)
                t.column("value_bool", .boolean)
                t.column("value_time", .text)
                t.column("value_num", .double)
                t.column("value_text", .text)
                t.primaryKey(["date", "item_id"])   // also the index on date
            }
        }
        // Workout logging (Strength step B). set_log has never held data — no code wrote to it
        // before this migration — so it is rebuilt with a required link to its workout exercise.
        migrator.registerMigration("v4_workout_logging") { db in
            guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM set_log") == 0 else {
                throw AppDatabaseError.unexpectedData("set_log")
            }
            try db.alter(table: "workout_session") { t in
                t.add(column: "name", .text)
                t.add(column: "rest_ends_at", .datetime)
            }
            try db.create(table: "session_exercise") { t in
                t.primaryKey("id", .text)
                t.column("session_id", .text).notNull()
                    .references("workout_session", onDelete: .cascade)
                t.column("exercise_id", .text).notNull().indexed()
                    .references("exercise", onDelete: .restrict)
                t.column("position", .integer).notNull()
                t.column("tracking", .text).notNull()
                    .check(sql: "tracking IN ('weight_reps', 'duration', 'assisted')")
                t.column("rest_seconds", .integer).check { $0 >= 0 }
                t.column("superset_group", .integer)
                t.column("notes", .text)
            }
            try db.create(index: "session_exercise_on_session_position", on: "session_exercise",
                          columns: ["session_id", "position"])

            try db.drop(table: "set_log")
            try db.create(table: "set_log") { t in
                t.primaryKey("id", .text)
                t.column("session_id", .text).notNull()
                    .references("workout_session", onDelete: .cascade)
                t.column("session_exercise_id", .text).notNull()
                    .references("session_exercise", onDelete: .cascade)
                t.column("exercise_id", .text).notNull()
                    .references("exercise", onDelete: .restrict)
                t.column("position", .integer).notNull()
                t.column("set_type", .text).notNull()
                    .check(sql: "set_type IN ('warmup', 'working', 'drop', 'failure')")
                t.column("reps", .integer).check { $0 >= 0 }
                t.column("weight_kg", .double)                  // negative = assisted
                t.column("duration_seconds", .double).check { $0 >= 0 }
                t.column("rpe", .double).check { $0 >= 6 && $0 <= 10 }
                t.column("rir", .integer).check { $0 >= 0 }
                t.column("started_at", .datetime)   // null when only "Done" was tapped
                t.column("ended_at", .datetime)     // null until the set is ticked
                t.column("notes", .text)
            }
            try db.create(index: "set_log_on_session_exercise_position", on: "set_log",
                          columns: ["session_exercise_id", "position"])
            try db.create(index: "set_log_on_session", on: "set_log", columns: ["session_id"])
            try db.create(index: "set_log_on_exercise_ended_at", on: "set_log",
                          columns: ["exercise_id", "ended_at"])
            try db.create(index: "set_log_on_ended_at", on: "set_log", columns: ["ended_at"])

            try db.alter(table: "routine") { t in
                t.add(column: "rest_seconds", .integer)
            }
            try db.alter(table: "routine_item") { t in
                t.add(column: "tracking", .text)
                t.add(column: "hold_seconds", .integer)
                t.add(column: "rest_seconds", .integer)
                t.add(column: "superset_group", .integer)
            }
        }
        // Routines (Strength step C): order in "My Routines", and targets copied into a workout.
        migrator.registerMigration("v5_routines") { db in
            try db.alter(table: "routine") { t in
                t.add(column: "position", .integer).notNull().defaults(to: 0)
            }
            try db.alter(table: "session_exercise") { t in
                t.add(column: "target_rep_min", .integer)
                t.add(column: "target_rep_max", .integer)
                t.add(column: "target_hold_seconds", .integer)
            }
        }
        // Habit journal (Phase 4).
        migrator.registerMigration("v6_journal") { db in
            try db.alter(table: "journal_item") { t in
                t.add(column: "key", .text)                       // built-in items ("creatine")
                t.add(column: "insight_threshold", .double)
                t.add(column: "insights_enabled", .boolean).notNull().defaults(to: true)
                t.add(column: "health_source", .text)
                t.add(column: "created_at", .datetime)
            }
            try db.create(index: "journal_item_on_key", on: "journal_item", columns: ["key"], unique: true)
            try db.alter(table: "journal_entry") { t in
                t.add(column: "source", .text).notNull().defaults(to: "manual")   // manual | health
                t.add(column: "updated_at", .datetime)
            }
        }
        // Per-set cardio cost (Phase 6): quality reasons on set_metrics, session-level loads.
        migrator.registerMigration("v7_set_cost") { db in
            try db.alter(table: "set_metrics") { t in
                t.add(column: "baseline_bpm", .double)
                t.add(column: "peak_bpm", .double)
                t.add(column: "samples", .integer)
                t.add(column: "quality", .text)          // null = ok; else a SetCost.Quality reason
            }
            try db.create(table: "session_metrics") { t in
                t.primaryKey("session_id", .text).references("workout_session", onDelete: .cascade)
                t.column("hk_workout_uuid", .text)
                t.column("hr_trimp", .double)
                t.column("hr_minutes", .double)
                t.column("hr_coverage", .double)
                t.column("srpe_load", .double)
                t.column("hr_rest_bpm", .double)
                t.column("hr_max_bpm", .double)
                t.column("hr_max_source", .text)          // observed | tanaka
                t.column("sex", .text)
                t.column("computed_at", .datetime).notNull()
                t.column("algo_version", .integer).notNull()
            }
        }
        // Today dials (Phase 5): scores, bands and calibration on daily_metrics; per-workout loads.
        migrator.registerMigration("v8_daily_scores") { db in
            try db.alter(table: "daily_metrics") { t in
                t.add(column: "rhr_baseline_sd", .double)
                t.add(column: "hrv_rolling", .double)
                t.add(column: "hrv_lower", .double)
                t.add(column: "hrv_upper", .double)
                t.add(column: "hrv_flag", .integer).notNull().defaults(to: 0)
                t.add(column: "sleep_baseline", .double)
                t.add(column: "sleep_baseline_sd", .double)
                t.add(column: "recovery_calibrating", .integer).notNull().defaults(to: 0)
                t.add(column: "strain_score", .double)
                t.add(column: "strain_reference", .double)
                t.add(column: "strain_calibrating", .integer).notNull().defaults(to: 0)
                t.add(column: "sleep_need", .double)
                t.add(column: "sleep_score", .double)
                t.add(column: "sleep_calibrating", .integer).notNull().defaults(to: 0)
            }
            try db.create(table: "workout_load") { t in
                t.primaryKey("id", .text)                 // HealthKit UUID or "session:<id>"
                t.column("date", .text).notNull().indexed()
                t.column("start", .datetime).notNull()
                t.column("end", .datetime).notNull()
                t.column("activity", .text).notNull()
                t.column("source", .text).notNull().check(sql: "source IN ('hr', 'srpe', 'none')")
                t.column("load", .double).notNull()
                t.column("hr_coverage", .double)
                t.column("session_id", .text).references("workout_session", onDelete: .setNull)
                t.column("computed_at", .datetime).notNull()
                t.column("algo_version", .integer).notNull()
            }
        }
        // Phase 7: cardio analysis tables; workout_load may mark a workout as an overlap.
        migrator.registerMigration("v9_cardio") { db in
            // SQLite can't alter a CHECK constraint → rebuild workout_load (same columns, same order).
            try db.create(table: "workout_load_v9") { t in
                t.primaryKey("id", .text)
                t.column("date", .text).notNull()
                t.column("start", .datetime).notNull()
                t.column("end", .datetime).notNull()
                t.column("activity", .text).notNull()
                t.column("source", .text).notNull().check(sql: "source IN ('hr', 'srpe', 'none', 'overlap')")
                t.column("load", .double).notNull()
                t.column("hr_coverage", .double)
                t.column("session_id", .text).references("workout_session", onDelete: .setNull)
                t.column("computed_at", .datetime).notNull()
                t.column("algo_version", .integer).notNull()
            }
            try db.execute(sql: "INSERT INTO workout_load_v9 SELECT * FROM workout_load")
            try db.drop(table: "workout_load")
            try db.rename(table: "workout_load_v9", to: "workout_load")
            try db.create(index: "workout_load_on_date", on: "workout_load", columns: ["date"])

            try db.create(table: "cardio_session") { t in
                t.primaryKey("id", .text)                 // Apple Health workout UUID
                t.column("template_id", .text).references("cardio_template", onDelete: .setNull)
                t.column("plan_name", .text)
                t.column("start", .datetime).notNull().indexed()
                t.column("end", .datetime).notNull()
                t.column("activity", .text).notNull()
                t.column("duration_s", .double).notNull()
                t.column("distance_m", .double)
                t.column("avg_hr", .double)
                t.column("max_hr", .double)
                t.column("hr_rest_bpm", .double)
                t.column("hr_max_bpm", .double)
                t.column("zone_source", .text)
                for z in 1...5 { t.column("zone\(z)_bpm", .double) }
                t.column("below_zone_s", .double).notNull().defaults(to: 0)
                for z in 1...5 { t.column("zone\(z)_s", .double).notNull().defaults(to: 0) }
                t.column("banister_trimp", .double)
                t.column("edwards_trimp", .double)
                t.column("hr_coverage", .double)
                t.column("hrr60", .double)
                t.column("hrr60_source", .text)
                t.column("alignment", .text).notNull()
                t.column("computed_at", .datetime).notNull()
                t.column("algo_version", .integer).notNull()
            }
            try db.create(table: "cardio_step") { t in
                t.column("session_id", .text).notNull().references("cardio_session", onDelete: .cascade)
                t.column("position", .integer).notNull()
                t.primaryKey(["session_id", "position"])
                t.column("kind", .text).notNull()
                t.column("block", .integer)
                t.column("iteration", .integer)
                t.column("goal", .text).notNull()
                t.column("target", .text)
                t.column("start_s", .double)
                t.column("end_s", .double)
                t.column("mean_hr", .double)
                t.column("in_fraction", .double)
                t.column("below_fraction", .double)
                t.column("above_fraction", .double)
                t.column("distance_m", .double)
                t.column("pace_s_per_km", .double)
                t.column("hit", .boolean)
            }
            try db.create(table: "cardio_split") { t in
                t.column("session_id", .text).notNull().references("cardio_session", onDelete: .cascade)
                t.column("position", .integer).notNull()
                t.primaryKey(["session_id", "position"])
                t.column("distance_m", .double).notNull()
                t.column("seconds", .double).notNull()
            }
        }
        // Phase 9: Watch strength logger.
        migrator.registerMigration("v10_watch_logger") { db in
            try db.alter(table: "workout_session") { t in
                t.add(column: "source", .text).notNull().defaults(to: "phone").check(sql: "source IN ('phone', 'watch')")
            }
            try db.alter(table: "journal_item") { t in
                t.add(column: "on_watch", .boolean).notNull().defaults(to: true)
            }
            // Highest Watch revision stored per session: older or repeated transfers are ignored.
            try db.create(table: "watch_workout_sync") { t in
                t.primaryKey("session_id", .text).references("workout_session", onDelete: .cascade)
                t.column("revision", .integer).notNull()
                t.column("received_at", .datetime).notNull()
            }
        }
        // Phase 2 E: PRs and trophies (derived; rebuilt from history here and after every change).
        migrator.registerMigration("v11_records") { db in
            try db.create(table: "personal_record") { t in
                t.primaryKey("id", .text)                 // session|exercise|kind|weight
                t.column("exercise_id", .text).notNull().indexed().references("exercise", onDelete: .cascade)
                t.column("session_id", .text).notNull().indexed().references("workout_session", onDelete: .cascade)
                t.column("set_id", .text).references("set_log", onDelete: .setNull)
                t.column("kind", .text).notNull()
                t.column("weight_kg", .double)
                t.column("value", .double).notNull()
                t.column("previous_value", .double).notNull()
                t.column("achieved_at", .datetime).notNull()
                t.column("algo_version", .integer).notNull()
            }
            try db.create(table: "award") { t in
                t.primaryKey("id", .text)                 // e.g. sessions_10, bw_bench_1.0
                t.column("kind", .text).notNull()
                t.column("title", .text).notNull()
                t.column("detail", .text).notNull()
                t.column("value", .double).notNull()
                t.column("achieved_at", .datetime).notNull()
                t.column("session_id", .text).references("workout_session", onDelete: .setNull)
                t.column("algo_version", .integer).notNull()
            }
            try AppDatabase.rebuildRecords(db)
        }
        return migrator
    }
}

public enum AppDatabaseError: Error, CustomStringConvertible {
    case appGroupUnavailable(String)
    case unexpectedData(String)

    public var description: String {
        switch self {
        case .appGroupUnavailable(let id):
            "App Group \(id) is unavailable — check the target's App Groups capability."
        case .unexpectedData(let table):
            "Migration expected \(table) to be empty; nothing was changed."
        }
    }
}

// MARK: - Debug info (Today ▸ long-press the title)

public struct DatabaseDebugInfo: Sendable {
    public struct TableCount: Sendable, Hashable {
        public var table: String
        public var rows: Int
    }

    public var path: String
    /// Applied migrations in order; the last one is the schema version.
    public var appliedMigrations: [String]
    public var tables: [TableCount]
}

extension AppDatabase {
    public func debugInfo() async throws -> DatabaseDebugInfo {
        let path = writer.path
        return try await writer.read { db in
            let names = try String.fetchAll(db, sql: """
                SELECT name FROM sqlite_master
                WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations'
                ORDER BY name
                """)
            let tables = try names.map { name in
                DatabaseDebugInfo.TableCount(
                    table: name,
                    rows: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(name.quotedDatabaseIdentifier)") ?? 0)
            }
            return DatabaseDebugInfo(
                path: path, appliedMigrations: try Self.migrator.appliedMigrations(db), tables: tables)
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
