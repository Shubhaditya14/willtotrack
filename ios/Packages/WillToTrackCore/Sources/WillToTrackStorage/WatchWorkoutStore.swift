import Foundation
import GRDB
import WillToTrackModels

public enum WatchApplyResult: Equatable, Sendable {
    /// Same or older revision than stored (a repeated transfer).
    case ignored
    case applied(finished: Bool)
    case discarded
}

/// The iPhone side of the Watch logger: routines for the picker, and Watch sessions stored as
/// ordinary workout rows (source = watch) so history, export and set cost treat them like mine.
extension AppDatabase {
    // MARK: Routines → Watch

    public func watchRoutines() async throws -> [WatchRoutine] {
        try await writer.read { db in try Self.watchRoutines(db) }
    }

    public func observeWatchRoutines() -> some AsyncSequence<[WatchRoutine], any Error> {
        ValueObservation.tracking { db in try Self.watchRoutines(db) }
            .removeDuplicates()
            .values(in: writer)
    }

    static func watchRoutines(_ db: Database) throws -> [WatchRoutine] {
        let globalRest = try String.fetchOne(db, sql: "SELECT value FROM app_meta WHERE key = ?",
                                             arguments: [defaultRestKey]).flatMap(Int.init)
        return try Routine.order(Column("position")).fetchAll(db).map { routine in
            let items = try RoutineItem.filter(Column("routine_id") == routine.id).order(Column("position")).fetchAll(db)
            let exercises = try items.compactMap { item -> WatchRoutine.Exercise? in
                guard let exercise = try Exercise.fetchOne(db, key: item.exerciseID) else { return nil }
                let previous = try previousSets(exerciseID: exercise.id, excludingSession: "", db)
                let sets = routineSetTemplates(previous: previous, targetSets: item.targetSets).map {
                    WatchRoutine.PlannedSet(setType: $0.setType, reps: $0.reps, weightKg: $0.weightKg,
                                            durationSeconds: $0.durationSeconds)
                }
                return WatchRoutine.Exercise(
                    id: item.id, exerciseID: exercise.id, name: exercise.name,
                    tracking: try item.tracking ?? lastTracking(exercise.id, db) ?? .suggested(for: exercise),
                    restSeconds: RestTime.seconds(exercise: item.restSeconds, routine: routine.restSeconds, global: globalRest),
                    targetRepMin: item.repMin, targetRepMax: item.repMax, targetHoldSeconds: item.holdSeconds,
                    supersetGroup: item.supersetGroup, notes: item.notes, sets: sets)
            }
            return WatchRoutine(id: routine.id, name: routine.name, exercises: exercises)
        }
    }

    // MARK: Workouts ← Watch

    /// Stores a Watch session: newer revision → the session, its exercises and sets are replaced by
    /// the payload (by UUID); same or older → nothing (idempotent retries).
    @discardableResult
    public func applyWatchWorkout(_ payload: WatchWorkoutPayload, at now: Date = Date()) async throws -> WatchApplyResult {
        try await writer.write { db in
            let id = payload.session.id
            if let stored = try Int.fetchOne(db, sql: "SELECT revision FROM watch_workout_sync WHERE session_id = ?",
                                             arguments: [id]), stored >= payload.revision {
                return .ignored
            }
            let before = try Self.exerciseIDs(inSession: id, db)
            if payload.discarded {
                try WorkoutSession.deleteOne(db, key: id)   // cascades to its rows and the sync row
                try Self.refreshRecords(exerciseIDs: before, db)
                try Self.refreshAwards(db)
                return .discarded
            }
            var session = payload.session
            session.source = .watch
            session.restEndsAt = nil
            try session.upsert(db)
            // Exercises deleted on the iPhone since the routine was sent are skipped.
            let known = try Exercise.select(Column("id"), as: String.self)
                .filter(payload.exercises.map(\.exerciseID).contains(Column("id"))).fetchSet(db)
            let exercises = payload.exercises.filter { known.contains($0.exerciseID) && $0.sessionID == id }
            let exerciseIDs = Set(exercises.map(\.id))
            let sets = payload.sets.filter { exerciseIDs.contains($0.sessionExerciseID) && $0.sessionID == id }
            try SetLog.filter(Column("session_id") == id && !sets.map(\.id).contains(Column("id"))).deleteAll(db)
            try SessionExercise.filter(Column("session_id") == id && !exercises.map(\.id).contains(Column("id"))).deleteAll(db)
            for e in exercises { try e.upsert(db) }
            for s in sets { try s.upsert(db) }
            try db.execute(sql: """
                INSERT INTO watch_workout_sync (session_id, revision, received_at) VALUES (?, ?, ?)
                ON CONFLICT(session_id) DO UPDATE SET revision = excluded.revision, received_at = excluded.received_at
                """, arguments: [id, payload.revision, now])
            try Self.refreshRecords(exerciseIDs: before + exercises.map(\.exerciseID), db)
            if session.endedAt != nil { try Self.refreshAwards(db) }
            return .applied(finished: session.endedAt != nil)
        }
    }

    /// [session id: revision] stored, most recent first — sent back so the Watch can show "Synced".
    public func watchWorkoutAcks(limit: Int = 20) async throws -> [String: Int] {
        try await writer.read { db in
            Dictionary(try Row.fetchAll(db, sql: "SELECT session_id, revision FROM watch_workout_sync ORDER BY received_at DESC LIMIT ?",
                                        arguments: [limit]).map { ($0["session_id"], $0["revision"]) },
                       uniquingKeysWith: { a, _ in a })
        }
    }

    /// Finished Watch workouts since `date` whose set cost hasn't found the Apple workout's HR yet
    /// (it reaches the iPhone's Health some minutes after the workout).
    public func watchSessionsNeedingCost(since date: Date) async throws -> [String] {
        try await writer.read { db in
            try String.fetchAll(db, sql: """
                SELECT s.id FROM workout_session s
                LEFT JOIN session_metrics m ON m.session_id = s.id
                WHERE s.source = 'watch' AND s.ended_at IS NOT NULL AND s.ended_at >= ?
                  AND (m.session_id IS NULL OR m.hk_workout_uuid IS NULL)
                ORDER BY s.started_at
                """, arguments: [date])
        }
    }
}
