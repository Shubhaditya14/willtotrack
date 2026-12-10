import Testing
@testable import WillToTrackModels

private let zercher = Exercise(id: "1", name: "Barbell Zercher Squat", equipment: .barbell,
                               primaryMuscles: [.quads], secondaryMuscles: [.glutes], source: "t")
private let pullUp = Exercise(id: "2", name: "Pull-Up", equipment: .bodyweight,
                              primaryMuscles: [.lats], source: "t")
private let hidden = Exercise(id: "3", name: "Old Squat", equipment: .barbell,
                              primaryMuscles: [.quads], source: "t", archived: true)
private let all = [zercher, pullUp, hidden]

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

@Test func muscleFilterUsesPrimaryMusclesOnly() {
    #expect(names(.init(muscle: .quads)) == ["Barbell Zercher Squat"])
    #expect(names(.init(muscle: .glutes)).isEmpty)
}

@Test func equipmentFilterAndArchivedRows() {
    #expect(names(.init(equipment: .bodyweight)) == ["Pull-Up"])
    #expect(names(.init(searchText: "squat")) == ["Barbell Zercher Squat"])
    #expect(names(.init(searchText: "squat", includeArchived: true)).count == 2)
}
