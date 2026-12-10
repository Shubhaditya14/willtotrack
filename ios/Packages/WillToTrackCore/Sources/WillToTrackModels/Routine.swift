import Foundation

/// A saved workout plan ("Push day"): ordered exercises with targets.
public struct Routine: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var notes: String?
    /// Default rest for this routine's exercises; nil = Settings default.
    public var restSeconds: Int?
    /// Order in "My Routines".
    public var position: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String = UUID().uuidString, name: String, notes: String? = nil,
                restSeconds: Int? = nil, position: Int = 0, createdAt: Date = Date(),
                updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.notes = notes
        self.restSeconds = restSeconds
        self.position = position
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public enum CodingKeys: String, CodingKey {
        case id, name, notes, position
        case restSeconds = "rest_seconds"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

/// One exercise in a routine with its targets.
public struct RoutineItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var routineID: String
    public var exerciseID: String
    public var position: Int
    public var targetSets: Int?
    public var repMin: Int?
    public var repMax: Int?
    /// Target hold for timed exercises (seconds).
    public var holdSeconds: Int?
    /// Rest override for this exercise; nil = routine / Settings default.
    public var restSeconds: Int?
    /// nil = suggested from the exercise name.
    public var tracking: ExerciseTracking?
    public var supersetGroup: Int?
    public var notes: String?

    public init(id: String = UUID().uuidString, routineID: String, exerciseID: String,
                position: Int = 0, targetSets: Int? = 3, repMin: Int? = nil, repMax: Int? = nil,
                holdSeconds: Int? = nil, restSeconds: Int? = nil, tracking: ExerciseTracking? = nil,
                supersetGroup: Int? = nil, notes: String? = nil) {
        self.id = id
        self.routineID = routineID
        self.exerciseID = exerciseID
        self.position = position
        self.targetSets = targetSets
        self.repMin = repMin
        self.repMax = repMax
        self.holdSeconds = holdSeconds
        self.restSeconds = restSeconds
        self.tracking = tracking
        self.supersetGroup = supersetGroup
        self.notes = notes
    }

    public enum CodingKeys: String, CodingKey {
        case id, position, tracking, notes
        case routineID = "routine_id"
        case exerciseID = "exercise_id"
        case targetSets = "target_sets"
        case repMin = "rep_min"
        case repMax = "rep_max"
        case holdSeconds = "hold_seconds"
        case restSeconds = "rest_seconds"
        case supersetGroup = "superset_group"
    }

    /// Defaults for a newly added exercise: 3 × 8–12, or 3 × 30 s holds.
    public static func newItem(routineID: String, exercise: Exercise, position: Int) -> RoutineItem {
        let tracking = ExerciseTracking.suggested(for: exercise)
        return tracking == .duration
            ? RoutineItem(routineID: routineID, exerciseID: exercise.id, position: position,
                          targetSets: 3, holdSeconds: 30, tracking: tracking)
            : RoutineItem(routineID: routineID, exerciseID: exercise.id, position: position,
                          targetSets: 3, repMin: 8, repMax: 12, tracking: tracking)
    }
}

/// A routine with its exercises, for the preview and the editor.
public struct RoutineDetail: Hashable, Identifiable, Sendable {
    public struct Entry: Hashable, Identifiable, Sendable {
        public var item: RoutineItem
        public var exercise: Exercise
        public var id: String { item.id }

        public init(item: RoutineItem, exercise: Exercise) {
            self.item = item
            self.exercise = exercise
        }
    }

    public var routine: Routine
    public var entries: [Entry]
    public var id: String { routine.id }

    public init(routine: Routine, entries: [Entry]) {
        self.routine = routine
        self.entries = entries
    }
}

/// A row in "My Routines".
public struct RoutineSummary: Hashable, Identifiable, Sendable {
    public var routine: Routine
    public var exerciseNames: [String]
    public var totalSets: Int
    public var id: String { routine.id }

    public init(routine: Routine, exerciseNames: [String], totalSets: Int) {
        self.routine = routine
        self.exerciseNames = exerciseNames
        self.totalSets = totalSets
    }
}

/// Target text for an exercise: "3 × 8–12", "3 × 10", "3 × 30 s", "3 sets".
public enum RoutineTarget {
    public static func text(sets: Int?, repMin: Int?, repMax: Int?, holdSeconds: Int?,
                            tracking: ExerciseTracking) -> String {
        let count = sets.map { "\($0) × " } ?? ""
        if tracking == .duration, let holdSeconds { return "\(count)\(holdSeconds) s" }
        return switch (repMin, repMax) {
        case let (min?, max?) where min != max: "\(count)\(min)–\(max)"
        case let (min?, _): "\(count)\(min)"
        case let (nil, max?): "\(count)\(max)"
        case (nil, nil): sets.map { "\($0) sets" } ?? ""
        }
    }

    /// Placeholder for an empty reps/seconds field ("8–12").
    public static func placeholder(repMin: Int?, repMax: Int?, holdSeconds: Int?,
                                   tracking: ExerciseTracking) -> String? {
        if tracking == .duration { return holdSeconds.map(String.init) }
        return switch (repMin, repMax) {
        case let (min?, max?) where min != max: "\(min)–\(max)"
        case let (min?, _): "\(min)"
        case let (nil, max?): "\(max)"
        case (nil, nil): nil
        }
    }
}
