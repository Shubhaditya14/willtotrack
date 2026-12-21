import Foundation

/// PR kinds (same raw values as WillToTrackAlgorithms.PersonalRecords.Kind).
public enum PersonalRecordKind: String, Codable, CaseIterable, Sendable {
    case heaviestWeight = "heaviest_weight", e1rm, repsAtWeight = "reps_at_weight", setVolume = "set_volume"
    case longestHold = "longest_hold", sessionVolume = "session_volume"

    public var title: String {
        switch self {
        case .heaviestWeight: "Heaviest weight"
        case .e1rm: "Best estimated 1RM"
        case .repsAtWeight: "Most reps"
        case .setVolume: "Best set volume"
        case .longestHold: "Longest hold"
        case .sessionVolume: "Best session volume"
        }
    }
}

/// A PR (personal_record row): this session's best beat everything before it. Derived data —
/// recomputed from the sets whenever any set of the exercise changes.
public struct PersonalRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var exerciseID: String
    public var sessionID: String
    public var setID: String?
    public var kind: PersonalRecordKind
    /// reps_at_weight: the weight.
    public var weightKg: Double?
    public var value: Double
    public var previousValue: Double
    public var achievedAt: Date
    public var algoVersion: Int

    public init(exerciseID: String, sessionID: String, setID: String?, kind: PersonalRecordKind, weightKg: Double?,
                value: Double, previousValue: Double, achievedAt: Date, algoVersion: Int) {
        self.id = [sessionID, exerciseID, kind.rawValue, weightKg.map { String(Int(($0 * 100).rounded())) } ?? "-"]
            .joined(separator: "|")
        self.exerciseID = exerciseID
        self.sessionID = sessionID
        self.setID = setID
        self.kind = kind
        self.weightKg = weightKg
        self.value = value
        self.previousValue = previousValue
        self.achievedAt = achievedAt
        self.algoVersion = algoVersion
    }

    public enum CodingKeys: String, CodingKey {
        case id, kind, value
        case exerciseID = "exercise_id"
        case sessionID = "session_id"
        case setID = "set_id"
        case weightKg = "weight_kg"
        case previousValue = "previous_value"
        case achievedAt = "achieved_at"
        case algoVersion = "algo_version"
    }
}

/// A PR with what the screens need to print it.
public struct RecordLine: Hashable, Identifiable, Sendable {
    public var record: PersonalRecord
    public var exerciseName: String
    public var tracking: ExerciseTracking
    public var id: String { record.id }

    public init(record: PersonalRecord, exerciseName: String, tracking: ExerciseTracking) {
        self.record = record
        self.exerciseName = exerciseName
        self.tracking = tracking
    }
}

/// An all-time best (exercise screen); not necessarily a PR (the first session sets baselines).
public struct ExerciseBest: Hashable, Sendable {
    public var kind: PersonalRecordKind
    public var value: Double
    public var weightKg: Double?
    public var sessionID: String
    public var achievedAt: Date

    public init(kind: PersonalRecordKind, value: Double, weightKg: Double?, sessionID: String, achievedAt: Date) {
        self.kind = kind
        self.value = value
        self.weightKg = weightKg
        self.sessionID = sessionID
        self.achievedAt = achievedAt
    }
}

/// One past session of one exercise (exercise screen charts + history).
public struct ExerciseHistoryEntry: Hashable, Identifiable, Sendable {
    public var sessionID: String
    public var sessionName: String?
    public var date: Date
    public var tracking: ExerciseTracking
    public var sets: [SetLog]
    /// Σ kg × reps of working sets with weight.
    public var volumeKg: Double
    public var topWeightKg: Double?
    public var bestE1RM: Double?
    public var longestHoldSeconds: Double?
    public var id: String { sessionID }

    public init(sessionID: String, sessionName: String?, date: Date, tracking: ExerciseTracking, sets: [SetLog],
                volumeKg: Double, topWeightKg: Double?, bestE1RM: Double?, longestHoldSeconds: Double?) {
        self.sessionID = sessionID
        self.sessionName = sessionName
        self.date = date
        self.tracking = tracking
        self.sets = sets
        self.volumeKg = volumeKg
        self.topWeightKg = topWeightKg
        self.bestE1RM = bestE1RM
        self.longestHoldSeconds = longestHoldSeconds
    }
}

/// A trophy (award row), recomputed from my workouts.
public struct Award: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var kind: String
    public var title: String
    public var detail: String
    public var value: Double
    public var achievedAt: Date
    public var sessionID: String?
    public var algoVersion: Int

    public init(id: String, kind: String, title: String, detail: String, value: Double, achievedAt: Date,
                sessionID: String?, algoVersion: Int) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.value = value
        self.achievedAt = achievedAt
        self.sessionID = sessionID
        self.algoVersion = algoVersion
    }

    public enum CodingKeys: String, CodingKey {
        case id, kind, title, detail, value
        case achievedAt = "achieved_at"
        case sessionID = "session_id"
        case algoVersion = "algo_version"
    }
}
