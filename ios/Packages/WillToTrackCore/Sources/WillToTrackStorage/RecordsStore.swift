import Foundation
import GRDB
import WillToTrackAlgorithms
import WillToTrackModels

extension PersonalRecord: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "personal_record"
}

extension Award: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "award"
}

/// PRs and trophies (ALGORITHMS.md §9b/§9c). Both are derived from the sets: every write that
/// changes a completed set recomputes the affected exercises inside the same transaction, so
/// editing or deleting an old session leaves every later PR correct.
extension AppDatabase {
    // MARK: Recompute

    /// Everything, from scratch (migration backfill).
    static func rebuildRecords(_ db: Database) throws {
        let ids = try String.fetchAll(db, sql: "SELECT DISTINCT exercise_id FROM set_log WHERE ended_at IS NOT NULL")
        try refreshRecords(exerciseIDs: ids, db)
        try refreshAwards(db)
    }

    /// The completed sets of one exercise as the PR algorithm sees them, with its current tracking
    /// (sets logged under an older tracking type are left out — a switch to "assisted" makes
    /// negative kg incomparable with plain kg).
    static func recordInputs(exerciseID: String, _ db: Database) throws
        -> (tracking: ExerciseTracking, sets: [PersonalRecords.SetInput])? {
        let rows = try Row.fetchAll(db, sql: """
            SELECT l.id, l.session_id, s.started_at, l.ended_at, l.set_type, l.weight_kg, l.reps,
                   l.duration_seconds, e.tracking
            FROM set_log l
            JOIN workout_session s ON s.id = l.session_id
            JOIN session_exercise e ON e.id = l.session_exercise_id
            WHERE l.exercise_id = ? AND l.ended_at IS NOT NULL
            ORDER BY s.started_at, l.ended_at
            """, arguments: [exerciseID])
        guard let last = rows.last, let tracking = ExerciseTracking(rawValue: last["tracking"]) else { return nil }
        let sets = rows.filter { $0["tracking"] == tracking.rawValue }.map { r in
            PersonalRecords.SetInput(id: r["id"], sessionID: r["session_id"], sessionStart: r["started_at"],
                                     endedAt: r["ended_at"], isWarmup: r["set_type"] == SetType.warmup.rawValue,
                                     weightKg: r["weight_kg"], reps: r["reps"], durationSeconds: r["duration_seconds"])
        }
        return (tracking, sets)
    }

    static func algorithmTracking(_ t: ExerciseTracking) -> PersonalRecords.Tracking {
        switch t {
        case .weightReps: .weightReps
        case .assisted: .assisted
        case .duration: .duration
        }
    }

    static func refreshRecords(exerciseIDs: some Sequence<String>, _ db: Database) throws {
        let version = WillToTrackAlgorithms.algoVersion()
        for id in Set(exerciseIDs) {
            try PersonalRecord.filter(Column("exercise_id") == id).deleteAll(db)
            guard let (tracking, sets) = try recordInputs(exerciseID: id, db) else { continue }
            for r in PersonalRecords.detect(sets, tracking: algorithmTracking(tracking)) {
                guard let kind = PersonalRecordKind(rawValue: r.kind.rawValue) else { continue }
                try PersonalRecord(exerciseID: id, sessionID: r.sessionID, setID: r.setID, kind: kind, weightKg: r.weightKg,
                                   value: r.value, previousValue: r.previous, achievedAt: r.achievedAt,
                                   algoVersion: version).insert(db)
            }
        }
    }

    /// Exercises with sets in a session (call before deleting it, refresh after).
    static func exerciseIDs(inSession sessionID: String, _ db: Database) throws -> [String] {
        try String.fetchAll(db, sql: "SELECT DISTINCT exercise_id FROM set_log WHERE session_id = ?", arguments: [sessionID])
    }

    /// Finished workouts with their volume, and lift sets for the bodyweight ratios.
    static func milestoneInputs(_ db: Database) throws -> ([Milestones.SessionInput], [Milestones.LiftInput], Double?) {
        let sessions = try Row.fetchAll(db, sql: """
            SELECT s.id, s.started_at,
                   COALESCE(SUM(CASE WHEN l.ended_at IS NOT NULL AND l.set_type != 'warmup' AND l.weight_kg > 0
                                     AND l.reps > 0 THEN l.weight_kg * l.reps END), 0) AS volume
            FROM workout_session s LEFT JOIN set_log l ON l.session_id = s.id
            WHERE s.ended_at IS NOT NULL
            GROUP BY s.id
            """).map { Milestones.SessionInput(id: $0["id"], start: $0["started_at"], volumeKg: $0["volume"]) }
        let lifts = try Row.fetchAll(db, sql: """
            SELECT x.name, l.weight_kg, l.ended_at, l.session_id
            FROM set_log l
            JOIN exercise x ON x.id = l.exercise_id
            JOIN workout_session s ON s.id = l.session_id
            WHERE s.ended_at IS NOT NULL AND l.ended_at IS NOT NULL AND l.set_type != 'warmup'
              AND l.weight_kg > 0 AND l.reps >= 1
            """).compactMap { r -> Milestones.LiftInput? in
                guard let lift = Milestones.Lift.matching(exerciseName: r["name"]) else { return nil }
                return Milestones.LiftInput(lift: lift, weightKg: r["weight_kg"], date: r["ended_at"], sessionID: r["session_id"])
            }
        let bodyweight = try String.fetchOne(db, sql: "SELECT value FROM app_meta WHERE key = 'profile_body_weight_kg'")
            .flatMap(Double.init)
        return (sessions, lifts, bodyweight)
    }

    static func refreshAwards(_ db: Database) throws {
        let (sessions, lifts, bodyweight) = try milestoneInputs(db)
        let version = WillToTrackAlgorithms.algoVersion()
        try Award.deleteAll(db)
        for a in Milestones.compute(sessions: sessions, lifts: lifts, bodyweightKg: bodyweight) {
            try Award(id: a.id, kind: a.kind.rawValue, title: a.title, detail: a.detail, value: a.value,
                      achievedAt: a.achievedAt, sessionID: a.sessionID, algoVersion: version).insert(db)
        }
    }

    // MARK: Reading

    static func recordLines(_ request: QueryInterfaceRequest<PersonalRecord>, _ db: Database) throws -> [RecordLine] {
        try request.order(Column("achieved_at")).fetchAll(db).compactMap { r in
            guard let name = try String.fetchOne(db, sql: "SELECT name FROM exercise WHERE id = ?", arguments: [r.exerciseID])
            else { return nil }
            let tracking = try String.fetchOne(db, sql: """
                SELECT tracking FROM session_exercise WHERE session_id = ? AND exercise_id = ? LIMIT 1
                """, arguments: [r.sessionID, r.exerciseID]).flatMap(ExerciseTracking.init(rawValue:)) ?? .weightReps
            return RecordLine(record: r, exerciseName: name, tracking: tracking)
        }
    }

    /// PRs earned in one workout (summary, session detail).
    public func records(sessionID: String) async throws -> [RecordLine] {
        try await writer.read { db in try Self.recordLines(PersonalRecord.filter(Column("session_id") == sessionID), db) }
    }

    /// Live during a workout: re-emitted whenever a set completes.
    public func observeRecords(sessionID: String) -> some AsyncSequence<[PersonalRecord], any Error> {
        ValueObservation.tracking { db in try PersonalRecord.filter(Column("session_id") == sessionID).fetchAll(db) }
            .removeDuplicates()
            .values(in: writer)
    }

    /// PRs per workout (history badges), kept current.
    public func observeRecordCounts() -> some AsyncSequence<[String: Int], any Error> {
        ValueObservation.tracking { db in
            Dictionary(uniqueKeysWithValues: try Row.fetchAll(db, sql: """
                SELECT session_id, COUNT(*) AS n FROM personal_record GROUP BY session_id
                """).map { (row: Row) -> (String, Int) in (row["session_id"], row["n"]) })
        }
        .removeDuplicates()
        .values(in: writer)
    }

    /// Every PR of one exercise, newest first.
    public func records(exerciseID: String) async throws -> [RecordLine] {
        try await writer.read { db in
            try Self.recordLines(PersonalRecord.filter(Column("exercise_id") == exerciseID), db).reversed()
        }
    }

    /// All-time bests (includes baselines, which aren't PRs).
    public func exerciseBests(exerciseID: String) async throws -> (tracking: ExerciseTracking, bests: [ExerciseBest])? {
        try await writer.read { db in
            guard let (tracking, sets) = try Self.recordInputs(exerciseID: exerciseID, db) else { return nil }
            let bests = PersonalRecords.bests(sets, tracking: Self.algorithmTracking(tracking)).compactMap { b in
                PersonalRecordKind(rawValue: b.kind.rawValue).map {
                    ExerciseBest(kind: $0, value: b.value, weightKg: b.weightKg, sessionID: b.sessionID, achievedAt: b.achievedAt)
                }
            }
            return (tracking, bests)
        }
    }

    /// Each session I did this exercise in (finished ones), newest first.
    public func exerciseHistory(exerciseID: String) async throws -> [ExerciseHistoryEntry] {
        try await writer.read { db in
            let sessions = try WorkoutSession.fetchAll(db, sql: """
                SELECT DISTINCT s.* FROM workout_session s JOIN set_log l ON l.session_id = s.id
                WHERE l.exercise_id = ? AND l.ended_at IS NOT NULL AND s.ended_at IS NOT NULL
                ORDER BY s.started_at DESC
                """, arguments: [exerciseID])
            return try sessions.map { session in
                let tracking = try String.fetchOne(db, sql: """
                    SELECT tracking FROM session_exercise WHERE session_id = ? AND exercise_id = ? LIMIT 1
                    """, arguments: [session.id, exerciseID]).flatMap(ExerciseTracking.init(rawValue:)) ?? .weightReps
                let sets = try SetLog.fetchAll(db, sql: """
                    SELECT l.* FROM set_log l JOIN session_exercise e ON e.id = l.session_exercise_id
                    WHERE l.session_id = ? AND l.exercise_id = ? AND l.ended_at IS NOT NULL
                    ORDER BY e.position, l.position
                    """, arguments: [session.id, exerciseID])
                let working = sets.filter { $0.setType != .warmup }
                let weighted = working.compactMap { s in s.weightKg.flatMap { w in s.reps.map { (w, $0) } } }.filter { $0.0 > 0 && $0.1 >= 1 }
                return ExerciseHistoryEntry(
                    sessionID: session.id, sessionName: session.name, date: session.startedAt, tracking: tracking, sets: sets,
                    volumeKg: weighted.reduce(0) { $0 + $1.0 * Double($1.1) },
                    topWeightKg: working.filter { ($0.reps ?? 0) >= 1 }.compactMap(\.weightKg).max(),
                    bestE1RM: weighted.compactMap { StrengthMetrics.e1RMEpley(weight: $0.0, reps: $0.1) }.max(),
                    longestHoldSeconds: working.compactMap(\.durationSeconds).max())
            }
        }
    }

    // MARK: Trophies

    public func observeAwards() -> some AsyncSequence<[Award], any Error> {
        ValueObservation.tracking { db in try Award.order(Column("achieved_at").desc).fetchAll(db) }
            .removeDuplicates()
            .values(in: writer)
    }

    /// Current values toward each trophy kind (workouts, weekly streak, kg, × bodyweight per lift).
    public func trophyProgress(now: Date = Date()) async throws -> [String: Double] {
        try await writer.read { db in
            let (sessions, lifts, bodyweight) = try Self.milestoneInputs(db)
            return Milestones.progress(sessions: sessions, lifts: lifts, bodyweightKg: bodyweight, now: now)
        }
    }

    public func bodyweightKg() async throws -> Double? {
        try await profileValue("body_weight_kg").flatMap(Double.init)
    }

    /// Bodyweight for the ratio trophies (my entry or Apple Health); recomputes trophies.
    public func setBodyweightKg(_ kg: Double?) async throws {
        try await setProfileValue("body_weight_kg", kg.map { String($0) })
        try await writer.write { db in try Self.refreshAwards(db) }
    }
}
