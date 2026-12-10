/// The 10 spokes of the muscle radar chart. The 20 taxonomy muscles roll up into these
/// (docs/ALGORITHMS.md §9); the full 20 are listed under the chart.
public enum MuscleGroup: String, CaseIterable, Hashable, Sendable {
    case chest, shoulders, triceps, biceps, back, core, glutes, hamstrings, quads, calves

    public var displayName: String {
        switch self {
        case .chest: "Chest"
        case .shoulders: "Shoulders"
        case .triceps: "Triceps"
        case .biceps: "Biceps"
        case .back: "Back"
        case .core: "Core"
        case .glutes: "Glutes"
        case .hamstrings: "Hamstrings"
        case .quads: "Quads"
        case .calves: "Calves"
        }
    }

    public static func of(_ muscle: Muscle) -> MuscleGroup {
        switch muscle {
        case .chest: .chest
        case .frontDelts, .sideDelts, .rearDelts: .shoulders
        case .triceps: .triceps
        case .biceps, .forearms: .biceps
        case .lats, .upperBack, .traps, .lowerBack, .neck: .back
        case .abs, .obliques: .core
        case .glutes, .abductors: .glutes
        case .hamstrings: .hamstrings
        case .quads, .adductors: .quads
        case .calves: .calves
        }
    }

    public var muscles: [Muscle] { Muscle.allCases.filter { Self.of($0) == self } }
}

/// The muscles of one counted set (completed, not a warm-up).
public struct MuscleSetSample: Hashable, Sendable {
    public var primary: [Muscle]
    public var secondary: [Muscle]

    public init(primary: [Muscle], secondary: [Muscle]) {
        self.primary = primary
        self.secondary = secondary
    }
}

extension ActiveWorkout {
    /// Completed non-warm-up sets of this workout, for its muscle map.
    public var countedMuscleSets: [MuscleSetSample] {
        entries.flatMap { entry in
            entry.sets.filter { $0.isCompleted && $0.setType != .warmup }.map { _ in
                MuscleSetSample(primary: entry.exercise.primaryMuscles,
                                secondary: entry.exercise.secondaryMuscles)
            }
        }
    }
}
