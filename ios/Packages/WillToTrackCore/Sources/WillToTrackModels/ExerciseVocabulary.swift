/// Controlled vocabularies for exercises. Raw values are the ids used in exercises.json and the
/// database; they must match scripts/import_exercises.py and docs/DATA_MODEL.md.

/// The 20-muscle taxonomy (docs/DATA_MODEL.md), in display order.
public enum Muscle: String, Codable, CaseIterable, Hashable, Sendable {
    case quads, hamstrings, glutes, adductors, abductors, calves
    case chest, lats
    case upperBack = "upper_back"
    case traps
    case lowerBack = "lower_back"
    case frontDelts = "front_delts"
    case sideDelts = "side_delts"
    case rearDelts = "rear_delts"
    case biceps, triceps, forearms, abs, obliques, neck

    public var displayName: String {
        switch self {
        case .quads: "Quads"
        case .hamstrings: "Hamstrings"
        case .glutes: "Glutes"
        case .adductors: "Adductors"
        case .abductors: "Abductors"
        case .calves: "Calves"
        case .chest: "Chest"
        case .lats: "Lats"
        case .upperBack: "Upper back"
        case .traps: "Traps"
        case .lowerBack: "Lower back"
        case .frontDelts: "Front delts"
        case .sideDelts: "Side delts"
        case .rearDelts: "Rear delts"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .forearms: "Forearms"
        case .abs: "Abs"
        case .obliques: "Obliques"
        case .neck: "Neck"
        }
    }
}

public enum Equipment: String, Codable, CaseIterable, Hashable, Sendable {
    case barbell
    case ezBar = "ez_bar"
    case trapBar = "trap_bar"
    case dumbbell, kettlebell, cable, machine
    case smithMachine = "smith_machine"
    case band, bodyweight
    case medicineBall = "medicine_ball"
    case exerciseBall = "exercise_ball"
    case foamRoller = "foam_roller"
    case cardioMachine = "cardio_machine"
    case other

    public var displayName: String {
        switch self {
        case .barbell: "Barbell"
        case .ezBar: "EZ bar"
        case .trapBar: "Trap bar"
        case .dumbbell: "Dumbbell"
        case .kettlebell: "Kettlebell"
        case .cable: "Cable"
        case .machine: "Machine"
        case .smithMachine: "Smith machine"
        case .band: "Band"
        case .bodyweight: "Bodyweight"
        case .medicineBall: "Medicine ball"
        case .exerciseBall: "Exercise ball"
        case .foamRoller: "Foam roller"
        case .cardioMachine: "Cardio machine"
        case .other: "Other"
        }
    }
}

public enum ExerciseCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case strength, olympic, strongman, plyometrics, stretching, cardio

    public var displayName: String { rawValue.capitalized }
}

/// How an exercise's demo is shown (`exercise.demo_kind`).
public enum DemoKind: String, Codable, Hashable, Sendable {
    /// Looping GIF from the bundled dataset (`demo_files` = [gif]).
    case datasetGIF = "dataset_gif"
    /// Two-photo flipbook from free-exercise-db (`demo_files` = [jpg, jpg]).
    case datasetFrames = "dataset_frames"
    /// Reuses another exercise's demo (`demo_ref` = that exercise's id). Phase 2.3.
    case alias
    /// My own short video in the App Group (`demo_ref` = relative path). Phase 2.3.
    case userVideo = "user_video"
    case none
}
