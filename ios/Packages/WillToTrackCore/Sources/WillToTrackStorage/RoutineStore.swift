import Foundation
import GRDB
import WillToTrackModels

extension Routine: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "routine"
}

extension RoutineItem: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "routine_item"
}

public enum RoutineError: Error, Equatable, CustomStringConvertible {
    case emptyName
    case notFound
    case notFromRoutine

    public var description: String {
        switch self {
        case .emptyName: "Give the routine a name."
        case .notFound: "That routine no longer exists."
        case .notFromRoutine: "This workout wasn't started from a routine."
        }
    }
}

extension AppDatabase {
    // MARK: Reading

    /// "My Routines", in my order.
    public func observeRoutines() -> some AsyncSequence<[RoutineSummary], any Error> {
        ValueObservation
            .tracking { db in
                try Routine.order(Column("position"), Column("name")).fetchAll(db).map { routine in
                    let rows = try Row.fetchAll(db, sql: """
                        SELECT e.name, i.target_sets FROM routine_item i
                        JOIN exercise e ON e.id = i.exercise_id
                        WHERE i.routine_id = ? ORDER BY i.position
                        """, arguments: [routine.id])
                    return RoutineSummary(
                        routine: routine, exerciseNames: rows.map { $0["name"] },
                        totalSets: rows.reduce(0) { $0 + ($1["target_sets"] as Int? ?? 0) })
                }
            }
            .removeDuplicates()
            .values(in: writer)
    }

    public func routine(id: String) async throws -> RoutineDetail? {
        try await writer.read { db in try Self.loadRoutine(id, db) }
    }

    // MARK: Editing

    /// Creates or updates a routine and replaces its exercises with `detail.entries`, in order.
    @discardableResult
    public func saveRoutine(_ detail: RoutineDetail, at date: Date = Date()) async throws -> Routine {
        var routine = detail.routine
        routine.name = routine.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !routine.name.isEmpty else { throw RoutineError.emptyName }
        return try await writer.write { [routine] db in
            var routine = routine
            routine.updatedAt = date
            if try Routine.exists(db, key: routine.id) {
                try routine.update(db)
            } else {
                routine.createdAt = date
                routine.position = try Self.nextRoutinePosition(db)
                try routine.insert(db)
            }
            try Self.replaceItems(of: routine.id, with: detail.entries.map(\.item), db)
            return routine
        }
    }

    public func duplicateRoutine(id: String, at date: Date = Date()) async throws -> Routine {
        try await writer.write { db in
            guard let detail = try Self.loadRoutine(id, db) else { throw RoutineError.notFound }
            var copy = detail.routine
            copy.id = UUID().uuidString
            copy.name = "\(detail.routine.name) (copy)"
            copy.position = try Self.nextRoutinePosition(db)
            copy.createdAt = date
            copy.updatedAt = date
            try copy.insert(db)
            try Self.replaceItems(of: copy.id, with: detail.entries.map(\.item), db)
            return copy
        }
    }

    /// Deletes the routine; workouts done from it stay (their routine link becomes empty).
    public func deleteRoutine(id: String) async throws {
        _ = try await writer.write { db in try Routine.deleteOne(db, key: id) }
    }

    /// Saves the "My Routines" order.
    public func reorderRoutines(_ ids: [String]) async throws {
        try await writer.write { db in
            for (index, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE routine SET position = ? WHERE id = ?", arguments: [index, id])
            }
        }
    }

    // MARK: Workouts from and to routines

    /// Starts a workout with every exercise of the routine: its target number of working sets,
    /// pre-filled from last time (warm-ups from last time kept on top), targets and rest copied.
    @discardableResult
    public func startRoutine(id: String, at date: Date = Date(),
                             timeZone: TimeZone = .current) async throws -> WorkoutSession {
        try await writer.write { db in
            if try Self.activeSession(db) != nil { throw WorkoutError.alreadyInProgress }
            guard let routine = try Routine.fetchOne(db, key: id) else { throw RoutineError.notFound }
            let session = WorkoutSession(name: routine.name, startedAt: date,
                                         timeZone: timeZone.identifier, routineID: routine.id)
            try session.insert(db)
            let items = try RoutineItem.filter(Column("routine_id") == id)
                .order(Column("position")).fetchAll(db)
            for (position, planned) in items.enumerated() {
                guard let exercise = try Exercise.fetchOne(db, key: planned.exerciseID) else { continue }
                let item = SessionExercise(
                    sessionID: session.id, exerciseID: exercise.id, position: position,
                    tracking: try planned.tracking ?? Self.lastTracking(exercise.id, db)
                        ?? .suggested(for: exercise),
                    restSeconds: planned.restSeconds, supersetGroup: planned.supersetGroup,
                    notes: planned.notes, targetRepMin: planned.repMin, targetRepMax: planned.repMax,
                    targetHoldSeconds: planned.holdSeconds)
                try item.insert(db)
                let previous = try Self.previousSets(exerciseID: exercise.id,
                                                     excludingSession: session.id, db)
                let templates = Self.routineSetTemplates(previous: previous, targetSets: planned.targetSets)
                for (index, template) in templates.enumerated() {
                    try Self.newSet(item, position: index, from: template).insert(db)
                }
            }
            return session
        }
    }

    /// "Save as routine": the finished workout's exercises, order, set counts and rep range.
    @discardableResult
    public func saveWorkoutAsRoutine(sessionID: String, name: String,
                                     at date: Date = Date()) async throws -> Routine {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RoutineError.emptyName }
        return try await writer.write { db in
            guard let session = try WorkoutSession.fetchOne(db, key: sessionID) else {
                throw WorkoutError.notFound
            }
            let workout = try Self.loadWorkout(session, db)
            let routine = Routine(name: trimmed, position: try Self.nextRoutinePosition(db),
                                  createdAt: date, updatedAt: date)
            try routine.insert(db)
            let items = workout.entries.map { Self.plannedItem(from: $0, routineID: routine.id, keeping: nil) }
            try Self.replaceItems(of: routine.id, with: items, db)
            try db.execute(sql: "UPDATE workout_session SET routine_id = ? WHERE id = ?",
                           arguments: [routine.id, sessionID])
            return routine
        }
    }

    /// "Update routine with these changes": exercises, order and set counts from the workout;
    /// rep ranges, holds, rest and notes kept for exercises that were already in the routine.
    public func updateRoutineFromWorkout(sessionID: String, at date: Date = Date()) async throws {
        try await writer.write { db in
            guard let session = try WorkoutSession.fetchOne(db, key: sessionID) else {
                throw WorkoutError.notFound
            }
            guard let routineID = session.routineID,
                  var routine = try Routine.fetchOne(db, key: routineID)
            else { throw RoutineError.notFromRoutine }
            var existing: [String: RoutineItem] = [:]
            for item in try RoutineItem.filter(Column("routine_id") == routineID).fetchAll(db)
            where existing[item.exerciseID] == nil {
                existing[item.exerciseID] = item
            }
            let workout = try Self.loadWorkout(session, db)
            let items = workout.entries.map {
                Self.plannedItem(from: $0, routineID: routineID, keeping: existing[$0.exercise.id])
            }
            try Self.replaceItems(of: routineID, with: items, db)
            routine.updatedAt = date
            try routine.update(db)
        }
    }

    // MARK: Helpers

    static func loadRoutine(_ id: String, _ db: Database) throws -> RoutineDetail? {
        guard let routine = try Routine.fetchOne(db, key: id) else { return nil }
        let items = try RoutineItem.filter(Column("routine_id") == id).order(Column("position")).fetchAll(db)
        let entries = try items.compactMap { item in
            try Exercise.fetchOne(db, key: item.exerciseID).map { RoutineDetail.Entry(item: item, exercise: $0) }
        }
        return RoutineDetail(routine: routine, entries: entries)
    }

    static func replaceItems(of routineID: String, with items: [RoutineItem], _ db: Database) throws {
        try RoutineItem.filter(Column("routine_id") == routineID).deleteAll(db)
        for (position, item) in items.enumerated() {
            var item = item
            item.id = UUID().uuidString
            item.routineID = routineID
            item.position = position
            try item.insert(db)
        }
    }

    static func nextRoutinePosition(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM routine") ?? 0
    }

    static func lastTracking(_ exerciseID: String, _ db: Database) throws -> ExerciseTracking? {
        try String.fetchOne(db, sql: """
            SELECT e.tracking FROM session_exercise e
            JOIN workout_session s ON s.id = e.session_id
            WHERE e.exercise_id = ? AND s.ended_at IS NOT NULL
            ORDER BY s.started_at DESC LIMIT 1
            """, arguments: [exerciseID]).flatMap(ExerciseTracking.init(rawValue:))
    }

    /// Sets for a routine exercise: last time's warm-ups, then the target number of working sets
    /// pre-filled from last time's working sets (extra sets copy the last one).
    static func routineSetTemplates(previous: [PreviousSet], targetSets: Int?) -> [PreviousSet] {
        let warmups = previous.filter { $0.setType == .warmup }
        let working = previous.filter { $0.setType != .warmup }
        let count = max(targetSets ?? working.count, 1)
        let fallback = working.last.map {
            PreviousSet(setType: .working, reps: $0.reps, weightKg: $0.weightKg,
                        durationSeconds: $0.durationSeconds)
        } ?? PreviousSet(setType: .working, reps: nil, weightKg: nil, durationSeconds: nil)
        return warmups + (0..<count).map { $0 < working.count ? working[$0] : fallback }
    }

    /// A routine item describing what I did for one exercise in a workout.
    static func plannedItem(from entry: ActiveWorkout.Entry, routineID: String,
                            keeping old: RoutineItem?) -> RoutineItem {
        let working = entry.sets.filter { $0.isCompleted && $0.setType != .warmup }
        let reps = working.compactMap(\.reps)
        let hold = working.compactMap(\.durationSeconds).max().map { Int($0.rounded()) }
        return RoutineItem(
            routineID: routineID, exerciseID: entry.exercise.id,
            targetSets: max(working.count, 1),
            repMin: old?.repMin ?? reps.min(), repMax: old?.repMax ?? reps.max(),
            holdSeconds: old?.holdSeconds ?? hold,
            restSeconds: old?.restSeconds ?? entry.item.restSeconds,
            tracking: entry.item.tracking, supersetGroup: old?.supersetGroup,
            notes: old?.notes ?? entry.item.notes)
    }
}
