import Foundation

public enum SetType: String, Codable, CaseIterable, Hashable, Sendable {
    case warmup, working, drop, failure

    public var displayName: String {
        switch self {
        case .warmup: "Warm-up"
        case .working: "Working"
        case .drop: "Drop set"
        case .failure: "Failure"
        }
    }

    /// Short badge shown instead of the set number ("W", "D", "F").
    public var badge: String? {
        switch self {
        case .warmup: "W"
        case .working: nil
        case .drop: "D"
        case .failure: "F"
        }
    }
}

/// What a set records for an exercise.
public enum ExerciseTracking: String, Codable, CaseIterable, Hashable, Sendable {
    /// kg × reps (kg optional for bodyweight moves).
    case weightReps = "weight_reps"
    /// Hold for time (plank, dead hang).
    case duration
    /// Machine/band assistance: stored as negative kg × reps.
    case assisted

    public var displayName: String {
        switch self {
        case .weightReps: "Weight × reps"
        case .duration: "Time (hold)"
        case .assisted: "Assisted (−kg × reps)"
        }
    }

    /// Default from the exercise name; can be changed per exercise in a workout.
    public static func suggested(for exercise: Exercise) -> ExerciseTracking {
        let name = exercise.name.lowercased()
        if name.contains("assisted") { return .assisted }
        let holds = ["hold", "plank", "dead hang", "bar hang", "l-sit", "wall sit", "isometric"]
        return holds.contains { name.contains($0) } ? .duration : .weightReps
    }
}

public struct WorkoutSession: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String?
    public var startedAt: Date
    /// nil while the workout is in progress.
    public var endedAt: Date?
    public var timeZone: String
    public var routineID: String?
    /// Foster CR-10 session RPE (0–10). Different scale from per-set RPE.
    public var sessionRPE: Double?
    public var hkWorkoutUUID: String?
    public var notes: String?
    /// When the running rest timer ends (survives an app kill).
    public var restEndsAt: Date?
    /// Where it was logged. A Watch workout in progress isn't the phone's active workout.
    public var source: Source

    public enum Source: String, Codable, Sendable {
        case phone, watch
    }

    public init(id: String = UUID().uuidString, name: String? = nil, startedAt: Date,
                endedAt: Date? = nil, timeZone: String = TimeZone.current.identifier,
                routineID: String? = nil, sessionRPE: Double? = nil, hkWorkoutUUID: String? = nil,
                notes: String? = nil, restEndsAt: Date? = nil, source: Source = .phone) {
        self.id = id
        self.name = name
        self.source = source
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.timeZone = timeZone
        self.routineID = routineID
        self.sessionRPE = sessionRPE
        self.hkWorkoutUUID = hkWorkoutUUID
        self.notes = notes
        self.restEndsAt = restEndsAt
    }

    public enum CodingKeys: String, CodingKey {
        case id, name, notes, source
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case timeZone = "time_zone"
        case routineID = "routine_id"
        case sessionRPE = "session_rpe"
        case hkWorkoutUUID = "hk_workout_uuid"
        case restEndsAt = "rest_ends_at"
    }
}

/// One exercise inside a workout, in order.
public struct SessionExercise: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var sessionID: String
    public var exerciseID: String
    public var position: Int
    public var tracking: ExerciseTracking
    /// Rest after each set of this exercise; nil = routine or global default.
    public var restSeconds: Int?
    /// Exercises sharing a group number form a superset (not used by the UI yet).
    public var supersetGroup: Int?
    public var notes: String?
    /// Targets copied from the routine when it was started (nil for an empty workout).
    public var targetRepMin: Int?
    public var targetRepMax: Int?
    public var targetHoldSeconds: Int?

    public init(id: String = UUID().uuidString, sessionID: String, exerciseID: String,
                position: Int, tracking: ExerciseTracking, restSeconds: Int? = nil,
                supersetGroup: Int? = nil, notes: String? = nil, targetRepMin: Int? = nil,
                targetRepMax: Int? = nil, targetHoldSeconds: Int? = nil) {
        self.id = id
        self.sessionID = sessionID
        self.exerciseID = exerciseID
        self.position = position
        self.tracking = tracking
        self.restSeconds = restSeconds
        self.supersetGroup = supersetGroup
        self.notes = notes
        self.targetRepMin = targetRepMin
        self.targetRepMax = targetRepMax
        self.targetHoldSeconds = targetHoldSeconds
    }

    public enum CodingKeys: String, CodingKey {
        case id, position, tracking, notes
        case sessionID = "session_id"
        case exerciseID = "exercise_id"
        case restSeconds = "rest_seconds"
        case supersetGroup = "superset_group"
        case targetRepMin = "target_rep_min"
        case targetRepMax = "target_rep_max"
        case targetHoldSeconds = "target_hold_seconds"
    }
}

/// One set row. Completed when `endedAt` is set (the ✓ tap).
public struct SetLog: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var sessionID: String
    public var sessionExerciseID: String
    public var exerciseID: String
    /// Order within its session exercise (0-based).
    public var position: Int
    public var setType: SetType
    public var reps: Int?
    /// Negative for assisted sets.
    public var weightKg: Double?
    public var durationSeconds: Double?
    /// RIR-based RPE 6–10 (Zourdos et al. 2016), not the session CR-10 scale.
    public var rpe: Double?
    public var rir: Int?
    /// Set only when I tapped "Start set"; never guessed.
    public var startedAt: Date?
    public var endedAt: Date?
    public var notes: String?

    public var isCompleted: Bool { endedAt != nil }

    public init(id: String = UUID().uuidString, sessionID: String, sessionExerciseID: String,
                exerciseID: String, position: Int, setType: SetType = .working, reps: Int? = nil,
                weightKg: Double? = nil, durationSeconds: Double? = nil, rpe: Double? = nil,
                rir: Int? = nil, startedAt: Date? = nil, endedAt: Date? = nil, notes: String? = nil) {
        self.id = id
        self.sessionID = sessionID
        self.sessionExerciseID = sessionExerciseID
        self.exerciseID = exerciseID
        self.position = position
        self.setType = setType
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
        self.rpe = rpe
        self.rir = rir
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.notes = notes
    }

    public enum CodingKeys: String, CodingKey {
        case id, position, reps, rpe, rir, notes
        case sessionID = "session_id"
        case sessionExerciseID = "session_exercise_id"
        case exerciseID = "exercise_id"
        case setType = "set_type"
        case weightKg = "weight_kg"
        case durationSeconds = "duration_seconds"
        case startedAt = "started_at"
        case endedAt = "ended_at"
    }
}

/// What I did for set number n the last time I did this exercise ("60 kg × 8").
public struct PreviousSet: Hashable, Sendable {
    public var setType: SetType
    public var reps: Int?
    public var weightKg: Double?
    public var durationSeconds: Double?

    public init(setType: SetType, reps: Int?, weightKg: Double?, durationSeconds: Double?) {
        self.setType = setType
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
    }

    public init(_ set: SetLog) {
        self.init(setType: set.setType, reps: set.reps, weightKg: set.weightKg,
                  durationSeconds: set.durationSeconds)
    }
}

/// Everything the active-workout screen shows, read from the database in one go.
public struct ActiveWorkout: Hashable, Sendable {
    public struct Entry: Hashable, Identifiable, Sendable {
        public var item: SessionExercise
        public var exercise: Exercise
        public var sets: [SetLog]
        /// previous[n] = set n from the last finished session with this exercise.
        public var previous: [PreviousSet]

        public var id: String { item.id }

        public init(item: SessionExercise, exercise: Exercise, sets: [SetLog], previous: [PreviousSet]) {
            self.item = item
            self.exercise = exercise
            self.sets = sets
            self.previous = previous
        }
    }

    public var session: WorkoutSession
    public var entries: [Entry]

    public init(session: WorkoutSession, entries: [Entry]) {
        self.session = session
        self.entries = entries
    }
}

/// Totals for the finish summary and the history list.
public struct WorkoutSummary: Hashable, Sendable {
    public var duration: TimeInterval
    /// Σ kg × reps over completed non-warm-up sets with positive weight.
    public var volumeKg: Double
    public var completedSets: Int
    public var exerciseCount: Int

    public init(duration: TimeInterval, volumeKg: Double, completedSets: Int, exerciseCount: Int) {
        self.duration = duration
        self.volumeKg = volumeKg
        self.completedSets = completedSets
        self.exerciseCount = exerciseCount
    }

    public init(start: Date, end: Date, sets: [SetLog]) {
        let done = sets.filter(\.isCompleted)
        self.init(
            duration: end.timeIntervalSince(start),
            volumeKg: done.filter { $0.setType != .warmup }
                .reduce(0) { $0 + max($1.weightKg ?? 0, 0) * Double($1.reps ?? 0) },
            completedSets: done.count,
            exerciseCount: Set(done.map(\.sessionExerciseID)).count)
    }
}

/// Rest timer length: this exercise's override, else the routine's, else my global default.
public enum RestTime {
    public static let defaultSeconds = 180
    public static let choices = [0, 30, 45, 60, 90, 120, 150, 180, 240, 300]

    public static func seconds(exercise: Int?, routine: Int?, global: Int?) -> Int {
        exercise ?? routine ?? global ?? defaultSeconds
    }
}
