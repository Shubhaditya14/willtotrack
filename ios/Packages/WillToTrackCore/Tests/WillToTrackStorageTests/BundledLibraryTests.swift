import Foundation
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

/// The committed ios/WillToTrack/Resources/exercises.json, written by scripts/import_exercises.py.
private let bundledJSON = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // WillToTrackStorageTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // WillToTrackCore
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()  // ios
    .appending(path: "WillToTrack/Resources/exercises.json")

@Test func bundledLibraryDecodesWithTheSwiftVocabulary() throws {
    // Decoding fails if Python emits a muscle/equipment/category the Swift enums don't know.
    let lib = try ExerciseLibraryFile.load(from: bundledJSON)
    #expect(lib.muscles == Muscle.allCases, "taxonomy order must match scripts/import_exercises.py")
    #expect(lib.exercises.count > 1000)
    #expect(Set(lib.exercises.map(\.id)).count == lib.exercises.count)
    #expect(lib.exercises.contains { $0.name == "Barbell Zercher Squat" })
    let gifs = lib.exercises.compactMap(\.demo).filter { $0.kind == .gif }
    #expect(!gifs.isEmpty && gifs.allSatisfy { $0.attribution == "© Gym visual — https://gymvisual.com/" })
    #expect(lib.attributions.map(\.source) == ["hasaneyldrm", "free-exercise-db"])
}

@Test func bundledAliasDemosPointAtExercisesWithARealDemo() throws {
    let exercises = try ExerciseLibraryFile.load(from: bundledJSON).exercises.map(\.exercise)
    let byID = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })
    let aliased = exercises.filter { $0.demoKind == .alias }
    #expect(!aliased.isEmpty)
    for exercise in aliased {
        let target = try #require(exercise.demoRef.flatMap { byID[$0] }, "\(exercise.name)")
        #expect([.datasetGIF, .datasetFrames].contains(target.demoKind), "\(exercise.name)")
    }
}

@Test func commonGymNamesAreFoundInTheBundledLibrary() throws {
    let exercises = try ExerciseLibraryFile.load(from: bundledJSON).exercises.map(\.exercise)
    for (query, expected) in [("nordic", "Natural Glute Ham Raise"),
                              ("bulgarian split squat", "Dumbbell Single Leg Split Squat"),
                              ("rdl", "Barbell Romanian Deadlift"),
                              ("pec deck", "Lever Seated Fly"),
                              ("copenhagen", "Copenhagen Plank")] {
        let found = ExerciseFilter(searchText: query).apply(to: exercises).map(\.name)
        #expect(found.contains(expected), "\(query) -> \(found)")
    }
    #expect(exercises.filter { $0.source == "willtotrack" }.count >= 20)
}

@Test func bundledLibrarySeedsOnceThenIsUpToDate() async throws {
    let db = try AppDatabase.inMemory()
    let first = try await db.seedExercisesIfNeeded(from: bundledJSON)
    let lib = try ExerciseLibraryFile.load(from: bundledJSON)
    #expect(first.inserted == lib.exercises.count)
    #expect(try await db.exerciseCount() == lib.exercises.count)
    #expect(try await db.seedExercisesIfNeeded(from: bundledJSON).upToDate)
}
