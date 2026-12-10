/// Sets per muscle for the muscle map (docs/ALGORITHMS.md §9).
///
/// Callers pass only sets that count: completed (ticked) and not warm-ups. Each such set adds
/// `primaryWeight` to every primary muscle of its exercise and `secondaryWeight` to every
/// secondary muscle. Muscle ids are plain strings (WillToTrackModels.Muscle raw values) so this
/// module stays dependency-free.
public struct MuscleSetInput: Sendable, Equatable {
    public var primary: [String]
    public var secondary: [String]

    public init(primary: [String], secondary: [String]) {
        self.primary = primary
        self.secondary = secondary
    }
}

public enum MuscleVolume {
    public static let primaryWeight = 1.0
    public static let secondaryWeight = 0.5

    /// Weighted set count per muscle.
    public static func setsPerMuscle(_ sets: [MuscleSetInput]) -> [String: Double] {
        var totals: [String: Double] = [:]
        for set in sets {
            for muscle in Set(set.primary) { totals[muscle, default: 0] += primaryWeight }
            for muscle in Set(set.secondary).subtracting(set.primary) {
                totals[muscle, default: 0] += secondaryWeight
            }
        }
        return totals
    }

    /// Weighted set count per muscle *group*: one set counts at most once per group — the primary
    /// weight if any primary muscle is in the group, otherwise the secondary weight if any
    /// secondary muscle is. (A row hitting upper back and lats adds 1 to "Back", not 1.5.)
    public static func setsPerGroup(_ sets: [MuscleSetInput],
                                    group: (String) -> String?) -> [String: Double] {
        var totals: [String: Double] = [:]
        for set in sets {
            let primaryGroups = Set(set.primary.compactMap(group))
            let secondaryGroups = Set(set.secondary.compactMap(group)).subtracting(primaryGroups)
            for g in primaryGroups { totals[g, default: 0] += primaryWeight }
            for g in secondaryGroups { totals[g, default: 0] += secondaryWeight }
        }
        return totals
    }
}
