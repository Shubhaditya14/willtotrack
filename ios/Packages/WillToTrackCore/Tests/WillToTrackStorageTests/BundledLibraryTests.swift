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
    let gifs = lib.exercises.compactMap(\.demo).filter { $0.kind == "gif" }
    #expect(!gifs.isEmpty && gifs.allSatisfy { $0.attribution == "© Gym visual — https://gymvisual.com/" })
    #expect(lib.attributions.map(\.source) == ["hasaneyldrm", "free-exercise-db"])
}

@Test func bundledLibrarySeedsOnceThenIsUpToDate() async throws {
    let db = try AppDatabase.inMemory()
    let first = try await db.seedExercisesIfNeeded(from: bundledJSON)
    let lib = try ExerciseLibraryFile.load(from: bundledJSON)
    #expect(first.inserted == lib.exercises.count)
    #expect(try await db.exerciseCount() == lib.exercises.count)
    #expect(try await db.seedExercisesIfNeeded(from: bundledJSON).upToDate)
}
