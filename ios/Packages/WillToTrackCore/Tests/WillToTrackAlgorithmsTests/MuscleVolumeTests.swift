import Testing
@testable import WillToTrackAlgorithms

private let bench = MuscleSetInput(primary: ["chest"], secondary: ["triceps", "front_delts"])
private let row = MuscleSetInput(primary: ["upper_back"], secondary: ["lats", "biceps", "rear_delts"])

private let groups: [String: String] = [
    "chest": "Chest", "triceps": "Triceps", "front_delts": "Shoulders", "rear_delts": "Shoulders",
    "upper_back": "Back", "lats": "Back", "biceps": "Biceps",
]

@Test func primaryCountsOneSecondaryHalf() {
    let totals = MuscleVolume.setsPerMuscle([bench, bench, bench, row])
    #expect(totals["chest"] == 3)
    #expect(totals["triceps"] == 1.5 && totals["front_delts"] == 1.5)
    #expect(totals["upper_back"] == 1 && totals["lats"] == 0.5)
    #expect(totals["quads"] == nil)
}

@Test func aMuscleListedTwiceCountsOnce() {
    let odd = MuscleSetInput(primary: ["chest", "chest"], secondary: ["chest", "triceps"])
    #expect(MuscleVolume.setsPerMuscle([odd]) == ["chest": 1, "triceps": 0.5])
}

@Test func groupsCountEachSetAtMostOnce() {
    let totals = MuscleVolume.setsPerGroup([row, row, bench]) { groups[$0] }
    #expect(totals["Back"] == 2)            // upper back primary; lats secondary not added on top
    #expect(totals["Shoulders"] == 1.5)     // rear delts ×2 (row) + front delts (bench), all secondary
    #expect(totals["Biceps"] == 1 && totals["Chest"] == 1 && totals["Triceps"] == 0.5)
}

@Test func noSetsNoVolume() {
    #expect(MuscleVolume.setsPerMuscle([]).isEmpty)
    #expect(MuscleVolume.setsPerGroup([]) { _ in "x" }.isEmpty)
}
