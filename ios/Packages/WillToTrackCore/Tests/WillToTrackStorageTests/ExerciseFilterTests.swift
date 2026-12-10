import Testing
@testable import WillToTrackModels

private let zercher = Exercise(id: "1", name: "Barbell Zercher Squat", equipment: .barbell,
                               primaryMuscles: [.quads], secondaryMuscles: [.glutes], source: "t")
private let pullUp = Exercise(id: "2", name: "Pull-Up", equipment: .bodyweight,
                              primaryMuscles: [.lats], source: "t")
private let hidden = Exercise(id: "3", name: "Old Squat", equipment: .barbell,
                              primaryMuscles: [.quads], source: "t", archived: true)
private let nordic = Exercise(id: "4", name: "Natural Glute Ham Raise",
                              aliases: ["Nordic curl", "Natural GHR"], equipment: .bodyweight,
                              primaryMuscles: [.hamstrings], source: "t")
private let farmers = Exercise(id: "5", name: "Farmers Walk", aliases: ["Farmer's carry"],
                               equipment: .dumbbell, primaryMuscles: [.forearms], source: "t")
private let all = [zercher, pullUp, hidden, nordic, farmers]

private func names(_ filter: ExerciseFilter) -> [String] {
    filter.apply(to: all).map(\.name)
}

@Test func searchMatchesEveryWordInAnyOrderIgnoringCaseAndHyphens() {
    #expect(names(.init(searchText: "zercher sq")) == ["Barbell Zercher Squat"])
    #expect(names(.init(searchText: "SQUAT barbell")) == ["Barbell Zercher Squat"])
    #expect(names(.init(searchText: "pull up")) == ["Pull-Up"])
    #expect(names(.init(searchText: "pullup")) == ["Pull-Up"])
    #expect(names(.init(searchText: "zércher")) == ["Barbell Zercher Squat"])
    #expect(names(.init(searchText: "deadlift")).isEmpty)
}

@Test func searchMatchesAliasesAndReportsWhichOne() {
    #expect(names(.init(searchText: "nordic")) == ["Natural Glute Ham Raise"])
    #expect(ExerciseFilter(searchText: "nordic").matchedAlias(nordic) == "Nordic curl")
    #expect(ExerciseFilter(searchText: "glute ham").matchedAlias(nordic) == nil)  // name matched
    #expect(names(.init(searchText: "farmers carry")) == ["Farmers Walk"])     // apostrophe ignored
    #expect(names(.init(searchText: "farmer's walk")) == ["Farmers Walk"])
}

@Test func gymAbbreviationsAreExpanded() {
    #expect(names(.init(searchText: "bb zercher")) == ["Barbell Zercher Squat"])
    #expect(names(.init(searchText: "db walk")) == ["Farmers Walk"])  // equipment, not in the name
}

@Test func muscleFilterUsesPrimaryMusclesOnly() {
    #expect(names(.init(muscle: .quads)) == ["Barbell Zercher Squat"])
    #expect(names(.init(muscle: .glutes)).isEmpty)
}

@Test func equipmentFilterAndArchivedRows() {
    #expect(names(.init(equipment: .bodyweight)) == ["Pull-Up", "Natural Glute Ham Raise"])
    #expect(names(.init(searchText: "squat")) == ["Barbell Zercher Squat"])
    #expect(names(.init(searchText: "squat", includeArchived: true)).count == 2)
}
