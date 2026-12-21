import Foundation
import GRDB
import WillToTrackModels

extension WorkoutSession: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "workout_session"
}

extension SessionExercise: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "session_exercise"
}

extension SetLog: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "set_log"
}

public enum WorkoutError: Error, Equatable, CustomStringConvertible {
    case alreadyInProgress
    case notFound
    case emptyName
    case nameTaken(String)

    public var description: String {
        switch self {
        case .alreadyInProgress: "A workout is already in progress."
        case .notFound: "That workout item no longer exists."
        case .emptyName: "Give the exercise a name."
        case .nameTaken(let name): "An exercise called “\(name)” already exists."
        }
    }
}

/// A finished workout for the history list.
public struct SessionListItem: Hashable, Identifiable, Sendable {
    public var session: WorkoutSession
    public var summary: WorkoutSummary
    public var id: String { session.id }
}

/// Workout logging. Every method writes straight to SQLite, so force-quitting loses nothing;
/// screens observe the database instead of keeping their own copy.
extension AppDatabase {
    static let defaultRestKey = "default_rest_seconds"

    // MARK: Settings

    public func defaultRestSeconds() async throws -> Int {
        try await writer.read { db in try storedDefaultRest(db) ?? RestTime.defaultSeconds }
    }

    public func setDefaultRestSeconds(_ seconds: Int) async throws {
        try await writer.write { db in try setMeta(Self.defaultRestKey, String(seconds), db) }
    }

    private func storedDefaultRest(_ db: Database) throws -> Int? {
        try meta(Self.defaultRestKey, db).flatMap(Int.init)
    }

    // MARK: Session lifecycle

    /// Starts an empty workout. Only one workout can be in progress.
    @discardableResult
    public func startWorkout(name: String? = nil, at date: Date = Date(),
                             timeZone: TimeZone = .current) async throws -> WorkoutSession {
        try await writer.write { db in
            if try Self.activeSession(db) != nil { throw WorkoutError.alreadyInProgress }
            let session = WorkoutSession(name: name, startedAt: date, timeZone: timeZone.identifier)
            try session.insert(db)
            return session
        }
    }

    public func activeWorkout() async throws -> ActiveWorkout? {
        try await writer.read { db in try Self.activeSession(db).map { try Self.loadWorkout($0, db) } }
    }

    /// The in-progress workout (or nil), re-emitted after every change.
    public func observeActiveWorkout() -> some AsyncSequence<ActiveWorkout?, any Error> {
        ValueObservation
            .tracking { db in try Self.activeSession(db).map { try Self.loadWorkout($0, db) } }
            .removeDuplicates()
            .values(in: writer)
    }

    /// Removes sets that were never ticked and exercises left with no completed set, then closes
    /// the session. Returns the totals for the summary screen.
    public func finishWorkout(sessionID: String, at date: Date = Date(),
                              sessionRPE: Double? = nil) async throws -> WorkoutSummary {
        try await writer.write { db in
            guard var session = try WorkoutSession.fetchOne(db, key: sessionID) else {
                throw WorkoutError.notFound
            }
            try db.execute(sql: "DELETE FROM set_log WHERE session_id = ? AND ended_at IS NULL",
                           arguments: [sessionID])
            try db.execute(sql: """
                DELETE FROM session_exercise WHERE session_id = ?
                AND id NOT IN (SELECT session_exercise_id FROM set_log WHERE session_id = ?)
                """, arguments: [sessionID, sessionID])
            try Self.renumberExercises(sessionID, db)
            session.endedAt = date
            session.sessionRPE = sessionRPE
            session.restEndsAt = nil
            try session.update(db)
            try Self.refreshRecords(exerciseIDs: Self.exerciseIDs(inSession: sessionID, db), db)
            try Self.refreshAwards(db)
            let sets = try SetLog.filter(Column("session_id") == sessionID).fetchAll(db)
            return WorkoutSummary(start: session.startedAt, end: date, sets: sets)
        }
    }

    /// Deletes the workout and all its sets.
    public func discardWorkout(sessionID: String) async throws {
        try await deleteSession(id: sessionID)
    }

    /// Deletes a workout (in progress or from history) and recomputes PRs and trophies.
    public func deleteSession(id: String) async throws {
        try await writer.write { db in
            let exercises = try Self.exerciseIDs(inSession: id, db)
            try WorkoutSession.deleteOne(db, key: id)
            try Self.refreshRecords(exerciseIDs: exercises, db)
            try Self.refreshAwards(db)
        }
    }

    /// Foster CR-10 session RPE, e.g. rated ~30 min after finishing.
    public func setSessionRPE(sessionID: String, rpe: Double?) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE workout_session SET session_rpe = ? WHERE id = ?",
                           arguments: [rpe, sessionID])
        }
    }

    public func setRestEnd(sessionID: String, endsAt: Date?) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE workout_session SET rest_ends_at = ? WHERE id = ?",
                           arguments: [endsAt, sessionID])
        }
    }

    // MARK: Exercises in a workout

    /// Appends exercises, each pre-filled with as many sets as last time (kg/reps/type copied),
    /// or one empty working set the first time.
    public func addExercises(_ exerciseIDs: [String], to sessionID: String) async throws {
        try await writer.write { db in
            var position = try Int.fetchOne(db, sql: """
                SELECT COALESCE(MAX(position) + 1, 0) FROM session_exercise WHERE session_id = ?
                """, arguments: [sessionID]) ?? 0
            for exerciseID in exerciseIDs {
                guard let exercise = try Exercise.fetchOne(db, key: exerciseID) else {
                    throw WorkoutError.notFound
                }
                let item = SessionExercise(
                    sessionID: sessionID, exerciseID: exerciseID, position: position,
                    tracking: try Self.lastTracking(exerciseID, db) ?? .suggested(for: exercise))
                try item.insert(db)
                position += 1

                let previous = try Self.previousSets(exerciseID: exerciseID,
                                                     excludingSession: sessionID, db)
                let templates = previous.isEmpty
                    ? [PreviousSet(setType: .working, reps: nil, weightKg: nil, durationSeconds: nil)]
                    : previous
                for (index, template) in templates.enumerated() {
                    try Self.newSet(item, position: index, from: template).insert(db)
                }
            }
        }
    }

    public func removeExercise(sessionExerciseID: String) async throws {
        try await writer.write { db in
            guard let item = try SessionExercise.fetchOne(db, key: sessionExerciseID) else { return }
            try item.delete(db)
            try Self.renumberExercises(item.sessionID, db)
            try Self.refreshRecords(exerciseIDs: [item.exerciseID], db)
            try Self.refreshAwards(db)
        }
    }

    /// Moves an exercise up (-1) or down (+1) in the workout.
    public func moveExercise(sessionExerciseID: String, by offset: Int) async throws {
        try await writer.write { db in
            guard let item = try SessionExercise.fetchOne(db, key: sessionExerciseID) else { return }
            var ids = try String.fetchAll(db, sql: """
                SELECT id FROM session_exercise WHERE session_id = ? ORDER BY position
                """, arguments: [item.sessionID])
            guard let from = ids.firstIndex(of: item.id) else { return }
            let to = min(max(from + offset, 0), ids.count - 1)
            ids.insert(ids.remove(at: from), at: to)
            for (index, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE session_exercise SET position = ? WHERE id = ?",
                               arguments: [index, id])
            }
        }
    }

    /// Saves tracking type, rest override or notes for one exercise in the workout.
    public func updateSessionExercise(_ item: SessionExercise) async throws {
        try await writer.write { db in try item.update(db) }
    }

    // MARK: Sets

    /// Adds a set: pre-filled from the same set number last time, else a copy of the last set.
    public func addSet(to sessionExerciseID: String) async throws {
        try await writer.write { db in
            guard let item = try SessionExercise.fetchOne(db, key: sessionExerciseID) else {
                throw WorkoutError.notFound
            }
            let sets = try Self.sets(of: item.id, db)
            let previous = try Self.previousSets(exerciseID: item.exerciseID,
                                                 excludingSession: item.sessionID, db)
            let template: PreviousSet
            if sets.count < previous.count {
                template = previous[sets.count]
            } else if let last = sets.last {
                template = PreviousSet(setType: last.setType == .warmup ? .working : last.setType,
                                       reps: last.reps, weightKg: last.weightKg,
                                       durationSeconds: last.durationSeconds)
            } else {
                template = PreviousSet(setType: .working, reps: nil, weightKg: nil, durationSeconds: nil)
            }
            try Self.newSet(item, position: (sets.last?.position ?? -1) + 1, from: template).insert(db)
        }
    }

    /// Saves edited kg / reps / duration / RPE / RIR / type / notes. Never touches started_at /
    /// ended_at, so a late edit can't undo a ✓ that landed in between.
    public func updateSet(_ set: SetLog) async throws {
        try await writer.write { db in
            try set.update(db, columns: [SetLog.CodingKeys.setType, .reps, .weightKg,
                                         .durationSeconds, .rpe, .rir, .notes].map(\.rawValue))
            try Self.refreshAfterSetChange(exerciseID: set.exerciseID, sessionID: set.sessionID, db)
        }
    }

    public func deleteSet(id: String) async throws {
        try await writer.write { db in
            guard let set = try SetLog.fetchOne(db, key: id) else { return }
            try set.delete(db)
            for (index, other) in try Self.sets(of: set.sessionExerciseID, db).enumerated() {
                try db.execute(sql: "UPDATE set_log SET position = ? WHERE id = ?",
                               arguments: [index, other.id])
            }
            try Self.refreshAfterSetChange(exerciseID: set.exerciseID, sessionID: set.sessionID, db)
        }
    }

    /// "Start set": records started_at (never guessed if I only tick ✓).
    public func startSet(id: String, at date: Date = Date()) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE set_log SET started_at = ? WHERE id = ? AND started_at IS NULL",
                           arguments: [date, id])
        }
    }

    /// ✓: records ended_at and starts the rest timer. Returns when rest ends (nil = no rest).
    @discardableResult
    public func completeSet(id: String, at date: Date = Date()) async throws -> Date? {
        try await writer.write { db in
            guard var set = try SetLog.fetchOne(db, key: id),
                  let item = try SessionExercise.fetchOne(db, key: set.sessionExerciseID),
                  var session = try WorkoutSession.fetchOne(db, key: set.sessionID)
            else { throw WorkoutError.notFound }
            set.endedAt = date
            try set.update(db)
            try Self.refreshRecords(exerciseIDs: [set.exerciseID], db)   // live PR badge
            let routineRest = try session.routineID.flatMap {
                try Int.fetchOne(db, sql: "SELECT rest_seconds FROM routine WHERE id = ?", arguments: [$0])
            }
            let rest = RestTime.seconds(exercise: item.restSeconds, routine: routineRest,
                                        global: try storedDefaultRest(db))
            session.restEndsAt = rest > 0 ? date.addingTimeInterval(TimeInterval(rest)) : nil
            try session.update(db)
            return session.restEndsAt
        }
    }

    /// Un-ticks a set (keeps its values).
    public func uncompleteSet(id: String) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE set_log SET ended_at = NULL WHERE id = ?", arguments: [id])
            if let set = try SetLog.fetchOne(db, key: id) {
                try Self.refreshAfterSetChange(exerciseID: set.exerciseID, sessionID: set.sessionID, db)
            }
        }
    }

    /// Editing a past workout: one more completed set, a copy of the exercise's last set.
    public func addCompletedSet(to sessionExerciseID: String) async throws {
        try await writer.write { db in
            guard let item = try SessionExercise.fetchOne(db, key: sessionExerciseID),
                  let session = try WorkoutSession.fetchOne(db, key: item.sessionID) else { throw WorkoutError.notFound }
            let sets = try Self.sets(of: item.id, db)
            let last = sets.last
            let end = (last?.endedAt ?? session.endedAt ?? session.startedAt).addingTimeInterval(1)
            try SetLog(sessionID: item.sessionID, sessionExerciseID: item.id, exerciseID: item.exerciseID,
                       position: (last?.position ?? -1) + 1, setType: last?.setType == .warmup ? .working : (last?.setType ?? .working),
                       reps: last?.reps, weightKg: last?.weightKg, durationSeconds: last?.durationSeconds, endedAt: end).insert(db)
            try Self.refreshAfterSetChange(exerciseID: item.exerciseID, sessionID: item.sessionID, db)
        }
    }

    // MARK: History and suggestions

    public func observeRecentSessions(limit: Int = 30) -> some AsyncSequence<[SessionListItem], any Error> {
        ValueObservation
            .tracking { db in
                try WorkoutSession.filter(Column("ended_at") != nil)
                    .order(Column("started_at").desc).limit(limit).fetchAll(db)
                    .map { session in
                        let sets = try SetLog.filter(Column("session_id") == session.id).fetchAll(db)
                        return SessionListItem(
                            session: session,
                            summary: WorkoutSummary(start: session.startedAt,
                                                    end: session.endedAt ?? session.startedAt,
                                                    sets: sets))
                    }
            }
            .removeDuplicates()
            .values(in: writer)
    }

    /// A finished (or active) workout with its exercises and sets, for the session detail screen.
    public func workout(sessionID: String) async throws -> ActiveWorkout? {
        try await writer.read { db in
            try WorkoutSession.fetchOne(db, key: sessionID).map { try Self.loadWorkout($0, db) }
        }
    }

    /// Exercises I've done, most recently used first (top of the Add-exercise picker).
    public func recentExerciseIDs(limit: Int = 10) async throws -> [String] {
        try await writer.read { db in
            try String.fetchAll(db, sql: """
                SELECT exercise_id FROM set_log WHERE ended_at IS NOT NULL
                GROUP BY exercise_id ORDER BY MAX(ended_at) DESC LIMIT ?
                """, arguments: [limit])
        }
    }

    public func previousSets(exerciseID: String, excludingSession sessionID: String) async throws -> [PreviousSet] {
        try await writer.read { db in
            try Self.previousSets(exerciseID: exerciseID, excludingSession: sessionID, db)
        }
    }

    // MARK: Helpers

    /// PRs for the exercise; trophies too if the workout is finished (they count finished ones).
    static func refreshAfterSetChange(exerciseID: String, sessionID: String, _ db: Database) throws {
        try refreshRecords(exerciseIDs: [exerciseID], db)
        if try Bool.fetchOne(db, sql: "SELECT ended_at IS NOT NULL FROM workout_session WHERE id = ?", arguments: [sessionID]) == true {
            try refreshAwards(db)
        }
    }

    /// The iPhone's in-progress workout (a Watch workout in progress is the Watch's).
    static func activeSession(_ db: Database) throws -> WorkoutSession? {
        try WorkoutSession.filter(Column("ended_at") == nil && Column("source") == WorkoutSession.Source.phone.rawValue)
            .order(Column("started_at").desc).fetchOne(db)
    }

    static func loadWorkout(_ session: WorkoutSession, _ db: Database) throws -> ActiveWorkout {
        let items = try SessionExercise.filter(Column("session_id") == session.id)
            .order(Column("position")).fetchAll(db)
        let entries = try items.compactMap { item -> ActiveWorkout.Entry? in
            guard let exercise = try Exercise.fetchOne(db, key: item.exerciseID) else { return nil }
            return ActiveWorkout.Entry(
                item: item, exercise: exercise, sets: try sets(of: item.id, db),
                previous: try previousSets(exerciseID: item.exerciseID,
                                           excludingSession: session.id, db))
        }
        return ActiveWorkout(session: session, entries: entries)
    }

    static func sets(of sessionExerciseID: String, _ db: Database) throws -> [SetLog] {
        try SetLog.filter(Column("session_exercise_id") == sessionExerciseID)
            .order(Column("position")).fetchAll(db)
    }

    /// Completed sets of this exercise in the most recent *finished* session that has any,
    /// in workout order: previous[n] is "what I did for set n last time".
    static func previousSets(exerciseID: String, excludingSession sessionID: String,
                             _ db: Database) throws -> [PreviousSet] {
        guard let last = try String.fetchOne(db, sql: """
            SELECT s.id FROM workout_session s
            JOIN set_log l ON l.session_id = s.id
            WHERE l.exercise_id = ? AND l.ended_at IS NOT NULL
              AND s.ended_at IS NOT NULL AND s.id != ?
            ORDER BY s.started_at DESC LIMIT 1
            """, arguments: [exerciseID, sessionID])
        else { return [] }
        return try SetLog.fetchAll(db, sql: """
            SELECT l.* FROM set_log l JOIN session_exercise e ON e.id = l.session_exercise_id
            WHERE l.session_id = ? AND l.exercise_id = ? AND l.ended_at IS NOT NULL
            ORDER BY e.position, l.position
            """, arguments: [last, exerciseID]).map(PreviousSet.init)
    }

    static func newSet(_ item: SessionExercise, position: Int, from template: PreviousSet) -> SetLog {
        SetLog(sessionID: item.sessionID, sessionExerciseID: item.id, exerciseID: item.exerciseID,
               position: position, setType: template.setType, reps: template.reps,
               weightKg: template.weightKg, durationSeconds: template.durationSeconds)
    }

    static func renumberExercises(_ sessionID: String, _ db: Database) throws {
        let ids = try String.fetchAll(db, sql: """
            SELECT id FROM session_exercise WHERE session_id = ? ORDER BY position
            """, arguments: [sessionID])
        for (index, id) in ids.enumerated() {
            try db.execute(sql: "UPDATE session_exercise SET position = ? WHERE id = ?",
                           arguments: [index, id])
        }
    }
}

// MARK: - Custom exercises

extension AppDatabase {
    /// "New exercise based on …": my name, everything else (muscles, equipment, category, demo)
    /// inherited from an existing exercise. Saved as a custom row that reseeding never touches.
    public func createCustomExercise(name: String, basedOn baseID: String) async throws -> Exercise {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw WorkoutError.emptyName }
        return try await writer.write { db in
            if try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM exercise WHERE lower(name) = lower(?)",
                                arguments: [trimmed]) ?? 0 > 0 {
                throw WorkoutError.nameTaken(trimmed)
            }
            guard let base = try Exercise.fetchOne(db, key: baseID) else { throw WorkoutError.notFound }
            let demoTarget: String? = switch base.demoKind {
            case .none: nil
            case .alias: base.demoRef
            case .datasetGIF, .datasetFrames, .userVideo: base.id
            }
            let exercise = Exercise(
                id: "custom:\(UUID().uuidString)", name: trimmed, category: base.category,
                equipment: base.equipment, primaryMuscles: base.primaryMuscles,
                secondaryMuscles: base.secondaryMuscles,
                demoKind: demoTarget == nil ? .none : .alias, demoRef: demoTarget,
                thumbnail: base.thumbnail, source: "custom", isCustom: true)
            try exercise.insert(db)
            return exercise
        }
    }
}

// MARK: - Muscle map

extension AppDatabase {
    /// Completed non-warm-up sets that ended in [start, end), with their exercise's muscles.
    /// Re-emits whenever sets change (e.g. ticking a set during a workout updates "This week").
    public func observeCountedMuscleSets(from start: Date, to end: Date)
        -> some AsyncSequence<[MuscleSetSample], any Error> {
        ValueObservation
            .tracking { db in
                let decoder = JSONDecoder()
                return try Row.fetchAll(db, sql: """
                    SELECT e.primary_muscles, e.secondary_muscles FROM set_log l
                    JOIN exercise e ON e.id = l.exercise_id
                    WHERE l.ended_at >= ? AND l.ended_at < ? AND l.set_type != 'warmup'
                    """, arguments: [start, end]).map { row in
                    MuscleSetSample(
                        primary: try decoder.decode([Muscle].self, from: Data((row["primary_muscles"] as String).utf8)),
                        secondary: try decoder.decode([Muscle].self, from: Data((row["secondary_muscles"] as String).utf8)))
                }
            }
            .removeDuplicates()
            .values(in: writer)
    }
}
