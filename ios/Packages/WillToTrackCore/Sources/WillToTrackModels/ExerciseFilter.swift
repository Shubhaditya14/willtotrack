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

    /// Every search word must appear in the name (or one alias) plus the equipment, ignoring case,
    /// accents, hyphens and apostrophes: "zercher sq" finds "Barbell Zercher Squat", "pull up" finds
    /// "Pull-Up", "nordic" finds "Natural Glute Ham Raise" (alias "Nordic curl"), "db walk" finds
    /// the dumbbell "Farmers Walk".
    public func matches(_ exercise: Exercise) -> Bool {
        if exercise.archived && !includeArchived { return false }
        if let muscle, !exercise.primaryMuscles.contains(muscle) { return false }
        if let equipment, exercise.equipment != equipment { return false }
        let words = searchWords
        guard !words.isEmpty else { return true }
        let equipment = exercise.equipment.displayName
        return Self.text(exercise.name + equipment, contains: words)
            || exercise.aliases.contains { Self.text($0 + equipment, contains: words) }
    }

    /// The alias that matched the search when the name itself didn't (shown in the list row).
    public func matchedAlias(_ exercise: Exercise) -> String? {
        let words = searchWords
        let equipment = exercise.equipment.displayName
        guard !words.isEmpty, !Self.text(exercise.name + equipment, contains: words) else { return nil }
        return exercise.aliases.first { Self.text($0 + equipment, contains: words) }
    }

    public func apply(to exercises: [Exercise]) -> [Exercise] {
        exercises.filter(matches)
    }

    /// Gym shorthand expanded before matching.
    static let abbreviations = ["db": "dumbbell", "bb": "barbell", "kb": "kettlebell"]

    private var searchWords: [String] {
        Self.normalize(searchText).split(separator: " ").map { Self.abbreviations[String($0)] ?? String($0) }
    }

    private static func text(_ text: String, contains words: [String]) -> Bool {
        let compact = normalize(text).replacingOccurrences(of: " ", with: "")
        return words.allSatisfy { compact.contains($0) }
    }

    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
    }
}
