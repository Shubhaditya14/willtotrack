import Foundation

/// Library search and filters. Pure value logic so it can be tested without a database.
public struct ExerciseFilter: Equatable, Sendable {
    public var searchText = ""
    /// Matches exercises whose *primary* muscles include this one.
    public var muscle: Muscle?
    public var equipment: Equipment?
    public var includeArchived = false

    public init(searchText: String = "", muscle: Muscle? = nil, equipment: Equipment? = nil,
                includeArchived: Bool = false) {
        self.searchText = searchText
        self.muscle = muscle
        self.equipment = equipment
        self.includeArchived = includeArchived
    }

    public var isActive: Bool { muscle != nil || equipment != nil }

    /// Every search word must appear in the name, ignoring case, accents and hyphens:
    /// "zercher sq" finds "Barbell Zercher Squat", "pull up" finds "Pull-Up".
    public func matches(_ exercise: Exercise) -> Bool {
        if exercise.archived && !includeArchived { return false }
        if let muscle, !exercise.primaryMuscles.contains(muscle) { return false }
        if let equipment, exercise.equipment != equipment { return false }
        let words = Self.normalize(searchText).split(separator: " ")
        guard !words.isEmpty else { return true }
        let name = Self.normalize(exercise.name).replacingOccurrences(of: " ", with: "")
        return words.allSatisfy { name.contains($0) }
    }

    public func apply(to exercises: [Exercise]) -> [Exercise] {
        exercises.filter(matches)
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "-", with: "")
    }
}
