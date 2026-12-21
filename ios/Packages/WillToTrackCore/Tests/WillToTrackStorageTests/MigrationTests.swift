import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let allMigrations = ["v1", "v2_exercise_aliases", "v3_phase1b_tables", "v4_workout_logging",
                             "v5_routines", "v6_journal", "v7_set_cost",
                             "v8_daily_scores", "v9_cardio",
                             "v10_watch_logger", "v11_records"]
private let dataModelTables = [
    "app_meta", "award", "cardio_session", "cardio_split", "cardio_step", "cardio_template", "daily_metrics", "exercise", "journal_entry", "journal_item",
    "personal_record", "routine", "routine_item", "session_exercise", "session_metrics", "set_log", "set_metrics",
    "watch_workout_sync", "workout_load", "workout_session",
]

private func schema(_ db: Database) throws -> [String] {
    try String.fetchAll(db, sql: "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name")
}

private let squat = Exercise(id: "hasaneyldrm:0043", name: "Barbell Full Squat", equipment: .barbell,
                             primaryMuscles: [.quads], source: "hasaneyldrm", sourceID: "0043")

private func insertSession(_ db: Database, _ id: String, routine: String? = nil) throws {
    try db.execute(
        sql: "INSERT INTO workout_session (id, started_at, time_zone, routine_id) VALUES (?, ?, ?, ?)",
        arguments: [id, Date(), "Europe/London", routine])
}

private func insertSet(_ db: Database, _ id: String, session: String, exercise: String,
                       type: String = "working", rpe: Double? = nil) throws {
    let item = "item-\(session)-\(exercise)"
    try db.execute(sql: """
        INSERT OR IGNORE INTO session_exercise (id, session_id, exercise_id, position, tracking)
        SELECT ?, ?, ?, 0, 'weight_reps'
        WHERE EXISTS (SELECT 1 FROM workout_session WHERE id = ?)
          AND EXISTS (SELECT 1 FROM exercise WHERE id = ?)
        """, arguments: [item, session, exercise, session, exercise])
    try db.execute(sql: """
        INSERT INTO set_log (id, session_id, session_exercise_id, exercise_id, position, set_type, rpe)
        VALUES (?, ?, ?, ?, 0, ?, ?)
        """, arguments: [id, session, item, exercise, type, rpe])
}

/// Inserts report SQLITE_CONSTRAINT_FOREIGNKEY; blocked deletes (ON DELETE RESTRICT) report plain
/// SQLITE_CONSTRAINT with a "FOREIGN KEY constraint failed" message.
private func isForeignKeyError(_ error: any Error) -> Bool {
    guard let error = error as? DatabaseError, error.resultCode == .SQLITE_CONSTRAINT else { return false }
    return error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY
        || (error.message ?? "").contains("FOREIGN KEY")
}

private func isCheckError(_ error: any Error) -> Bool {
    (error as? DatabaseError)?.extendedResultCode == .SQLITE_CONSTRAINT_CHECK
}

@Test func migrationsRunOnAnEmptyDatabase() async throws {
    let db = try AppDatabase.inMemory()
    let info = try await db.debugInfo()
    #expect(info.appliedMigrations == allMigrations)
    #expect(info.tables.map(\.table) == dataModelTables)
    #expect(info.tables.allSatisfy { $0.rows == 0 })
}

@Test func migrationsAreIdempotent() throws {
    let queue = try DatabaseQueue()
    try AppDatabase.migrator.migrate(queue)
    let before = try queue.read(schema)
    try AppDatabase.migrator.migrate(queue)
    _ = try AppDatabase(queue)                      // the app's own open path runs it again too
    #expect(try queue.read(schema) == before)
    #expect(try queue.read { try AppDatabase.migrator.appliedMigrations($0) } == allMigrations)
}

@Test func upgradingThePhase2SchemaKeepsEveryRow() throws {
    // The state on my phone before this change: v1 + v2, seeded, custom, edited and archived rows.
    let queue = try DatabaseQueue()
    try AppDatabase.migrator.migrate(queue, upTo: "v2_exercise_aliases")
    try queue.write { db in
        try squat.insert(db)
        try Exercise(id: "custom:1", name: "Zercher RDL", equipment: .barbell,
                     primaryMuscles: [.hamstrings], source: "custom", isCustom: true).insert(db)
        try Exercise(id: "hasaneyldrm:0001", name: "My Sit-Up", aliases: ["crunchy"],
                     equipment: .bodyweight, primaryMuscles: [.abs], source: "hasaneyldrm",
                     userEdited: true).insert(db)
        try Exercise(id: "hasaneyldrm:0002", name: "Hidden", equipment: .cable,
                     primaryMuscles: [.biceps], source: "hasaneyldrm", archived: true).insert(db)
        try db.execute(sql: "INSERT INTO app_meta (key, value) VALUES ('exercise_dataset_version', 'abc')")
    }
    let rowsBefore = try queue.read { db in
        (try Row.fetchAll(db, sql: "SELECT * FROM exercise ORDER BY id"),
         try Row.fetchAll(db, sql: "SELECT * FROM app_meta ORDER BY key"))
    }

    _ = try AppDatabase(queue)                      // runs v3

    let rowsAfter = try queue.read { db in
        (try Row.fetchAll(db, sql: "SELECT * FROM exercise ORDER BY id"),
         try Row.fetchAll(db, sql: "SELECT * FROM app_meta ORDER BY key"))
    }
    #expect(rowsAfter.0 == rowsBefore.0 && rowsAfter.0.count == 4)
    #expect(rowsAfter.1 == rowsBefore.1)
    #expect(try queue.read { try AppDatabase.migrator.appliedMigrations($0) } == allMigrations)
}

@Test func foreignKeysAreEnforced() async throws {
    let db = try AppDatabase.inMemory()
    try await db.writer.write { db in
        try squat.insert(db)
        try insertSession(db, "s1")
        try insertSet(db, "set1", session: "s1", exercise: squat.id)
    }
    // A set must point at a real session and a real exercise.
    await #expect { try await db.writer.write { try insertSet($0, "x", session: "nope", exercise: squat.id) } }
        throws: { isForeignKeyError($0) }
    await #expect { try await db.writer.write { try insertSet($0, "y", session: "s1", exercise: "nope") } }
        throws: { isForeignKeyError($0) }
    // An exercise used by a set can't be deleted (history would break).
    await #expect { try await db.writer.write { _ = try Exercise.deleteOne($0, key: squat.id) } }
        throws: { isForeignKeyError($0) }
    // Deleting a session deletes its sets.
    let remaining = try await db.writer.write { db in
        try db.execute(sql: "DELETE FROM workout_session WHERE id = 's1'")
        return try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM set_log")
    }
    #expect(remaining == 0)
}

@Test func deletingARoutineKeepsItsWorkouts() async throws {
    let db = try AppDatabase.inMemory()
    let routineID = try await db.writer.write { db -> String? in
        try db.execute(sql: """
            INSERT INTO routine (id, name, created_at, updated_at) VALUES ('r1', 'Legs', ?, ?)
            """, arguments: [Date(), Date()])
        try insertSession(db, "s1", routine: "r1")
        try db.execute(sql: "DELETE FROM routine WHERE id = 'r1'")
        return try String.fetchOne(db, sql: "SELECT routine_id FROM workout_session WHERE id = 's1'")
    }
    #expect(routineID == nil)
}

@Test func checkConstraintsRejectInvalidSets() async throws {
    let db = try AppDatabase.inMemory()
    try await db.writer.write { db in
        try squat.insert(db)
        try insertSession(db, "s1")
    }
    await #expect { try await db.writer.write { try insertSet($0, "a", session: "s1", exercise: squat.id, type: "superset") } }
        throws: { isCheckError($0) }
    await #expect { try await db.writer.write { try insertSet($0, "b", session: "s1", exercise: squat.id, rpe: 5) } }
        throws: { isCheckError($0) }
    try await db.writer.write { try insertSet($0, "c", session: "s1", exercise: squat.id, rpe: 8.5) }
}

@Test func databaseFileLivesInsideTheGroupContainer() async throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let expected = AppDatabase.databaseURL(inGroupContainer: container)
    #expect(expected.path(percentEncoded: false)
        .hasPrefix(container.path(percentEncoded: false)))
    #expect(expected.pathComponents.suffix(2) == ["Database", "willtotrack.sqlite"])

    let db = try AppDatabase.open(inGroupContainer: container, observesSuspension: false)
    let info = try await db.debugInfo()
    #expect(info.path == expected.path(percentEncoded: false))
    #expect(FileManager.default.fileExists(atPath: info.path))
    #expect(info.appliedMigrations == allMigrations)
}
