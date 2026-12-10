import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private func entry(_ id: String, _ name: String, muscle: Muscle = .quads) -> ExerciseLibraryFile.Entry {
    .init(id: "hasaneyldrm:\(id)", source: "hasaneyldrm", sourceID: id, name: name,
          category: .strength, equipment: .barbell, primaryMuscles: [muscle],
          secondaryMuscles: [], instructions: ["Step 1"],
          demo: .init(kind: .gif, files: ["gv_\(id).gif"], thumbnail: "gv_\(id)_thumb.jpg",
                      attribution: "© Gym visual — https://gymvisual.com/"))
}

private func library(_ version: String, _ entries: [ExerciseLibraryFile.Entry]) -> ExerciseLibraryFile {
    .init(datasetVersion: version, muscles: Muscle.allCases, attributions: [], exercises: entries)
}

private func seed(_ db: AppDatabase, _ lib: ExerciseLibraryFile) async throws -> SeedResult {
    try await db.writer.write { try db.seedExercises(lib, $0) }
}

private func fetch(_ db: AppDatabase, _ id: String) async throws -> Exercise? {
    try await db.exercise(id: "hasaneyldrm:\(id)")
}

private let custom = Exercise(id: "custom:1", name: "Zercher RDL", equipment: .barbell,
                              primaryMuscles: [.hamstrings], source: "custom", isCustom: true)

@Test func migrationCreatesTables() async throws {
    let db = try AppDatabase.inMemory()
    let tables = try await db.writer.read { db in
        try ["exercise", "app_meta"].filter { try db.tableExists($0) }
    }
    #expect(tables == ["exercise", "app_meta"])
}

@Test func firstSeedInsertsEverythingAndRecordsVersion() async throws {
    let db = try AppDatabase.inMemory()
    let result = try await seed(db, library("v1", [entry("0001", "Squat"), entry("0002", "Deadlift")]))
    #expect(result == SeedResult(inserted: 2))
    #expect(try await db.exerciseCount() == 2)
    #expect(try await db.seededDatasetVersion() == "v1")
    let squat = try #require(try await fetch(db, "0001"))
    #expect(squat.demoKind == .datasetGIF && squat.demoFiles == ["gv_0001.gif"])
    #expect(squat.attribution == "© Gym visual — https://gymvisual.com/")
}

@Test func seedingTheSameVersionTwiceIsANoOp() async throws {
    let db = try AppDatabase.inMemory()
    let lib = library("v1", [entry("0001", "Squat")])
    _ = try await seed(db, lib)
    #expect(try await seed(db, lib) == SeedResult(upToDate: true))
    #expect(try await db.exerciseCount() == 1)
}

@Test func newVersionWithIdenticalContentWritesNothing() async throws {
    let db = try AppDatabase.inMemory()
    _ = try await seed(db, library("v1", [entry("0001", "Squat")]))
    #expect(try await seed(db, library("v2", [entry("0001", "Squat")])) == SeedResult())
    #expect(try await db.seededDatasetVersion() == "v2")
}

@Test func newVersionUpdatesChangedRowsAndInsertsNewOnes() async throws {
    let db = try AppDatabase.inMemory()
    _ = try await seed(db, library("v1", [entry("0001", "Squat")]))
    let result = try await seed(db, library("v2", [entry("0001", "Back Squat"), entry("0002", "Deadlift")]))
    #expect(result == SeedResult(inserted: 1, updated: 1))
    #expect(try await fetch(db, "0001")?.name == "Back Squat")
}

@Test func reseedNeverTouchesCustomOrEditedRows() async throws {
    let db = try AppDatabase.inMemory()
    _ = try await seed(db, library("v1", [entry("0001", "Squat")]))
    try await db.writer.write { db in
        try custom.insert(db)
        var mine = try #require(try Exercise.fetchOne(db, key: "hasaneyldrm:0001"))
        mine.name = "My Squat"
        mine.primaryMuscles = [.glutes]
        mine.userEdited = true
        try mine.update(db)
    }
    let result = try await seed(db, library("v2", [entry("0001", "Back Squat")]))
    #expect(result == SeedResult(keptUserEdits: 1))
    #expect(try await fetch(db, "0001")?.name == "My Squat")
    #expect(try await fetch(db, "0001")?.primaryMuscles == [.glutes])
    #expect(try await db.exercise(id: "custom:1") == custom)
}

@Test func reseedKeepsMyArchivedChoice() async throws {
    let db = try AppDatabase.inMemory()
    _ = try await seed(db, library("v1", [entry("0001", "Squat")]))
    try await db.writer.write { db in
        try db.execute(sql: "UPDATE exercise SET archived = 1")
    }
    _ = try await seed(db, library("v2", [entry("0001", "Back Squat")]))
    let squat = try #require(try await fetch(db, "0001"))
    #expect(squat.archived && squat.name == "Back Squat")
}

@Test func exercisesRemovedFromTheLibraryAreDeletedUnlessMine() async throws {
    let db = try AppDatabase.inMemory()
    _ = try await seed(db, library("v1", [entry("0001", "Squat"), entry("0002", "Deadlift"),
                                          entry("0003", "Lunge")]))
    try await db.writer.write { db in
        try custom.insert(db)
        try db.execute(sql: "UPDATE exercise SET user_edited = 1 WHERE id = 'hasaneyldrm:0003'")
    }
    let result = try await seed(db, library("v2", [entry("0001", "Squat")]))
    #expect(result == SeedResult(removed: 1, keptUserEdits: 0))
    #expect(try await fetch(db, "0002") == nil)
    #expect(try await fetch(db, "0003") != nil)      // I edited it
    #expect(try await db.exercise(id: "custom:1") != nil)
}

@Test func staleExercisesUsedByWorkoutsAreArchivedNotDeleted() async throws {
    let db = try AppDatabase.inMemory()
    _ = try await seed(db, library("v1", [entry("0001", "Squat"), entry("0002", "Deadlift"),
                                          entry("0003", "Lunge")]))
    try await db.writer.write { db in
        try db.execute(sql: """
            INSERT INTO workout_session (id, started_at, time_zone) VALUES ('s1', ?, 'Europe/London');
            INSERT INTO session_exercise (id, session_id, exercise_id, position, tracking)
            VALUES ('e1', 's1', 'hasaneyldrm:0002', 0, 'weight_reps');
            INSERT INTO set_log (id, session_id, session_exercise_id, exercise_id, position, set_type)
            VALUES ('set1', 's1', 'e1', 'hasaneyldrm:0002', 0, 'working');
            """, arguments: [Date()])
    }
    let result = try await seed(db, library("v2", [entry("0001", "Squat")]))
    #expect(result == SeedResult(removed: 1, archivedStale: 1))
    #expect(try await fetch(db, "0002")?.archived == true)   // still there for history
    #expect(try await fetch(db, "0003") == nil)
}

@Test func v2MigrationAddsEmptyAliasesToAnExistingV1Database() async throws {
    // My phone already ran v1; v2 must upgrade it in place.
    let queue = try DatabaseQueue()
    try AppDatabase.migrator.migrate(queue, upTo: "v1")
    try await queue.write { db in
        try db.execute(sql: """
            INSERT INTO exercise (id, name, category, equipment, primary_muscles, secondary_muscles,
                                  instructions, demo_kind, demo_files, source)
            VALUES ('custom:1', 'Zercher RDL', 'strength', 'barbell', '["hamstrings"]', '[]', '[]',
                    'none', '[]', 'custom')
            """)
    }
    let db = try AppDatabase(queue)
    #expect(try await db.exercise(id: "custom:1")?.aliases == [])
}

@Test func aliasesAndAliasDemosAreSeeded() async throws {
    let db = try AppDatabase.inMemory()
    var nordic = entry("0001", "Natural Glute Ham Raise", muscle: .hamstrings)
    nordic.aliases = ["Nordic curl"]
    var pause = entry("0002", "Pause Squat")
    pause.demo = .init(kind: .alias, files: [], ref: "hasaneyldrm:0043", thumbnail: "gv_0043_thumb.jpg")
    _ = try await seed(db, library("v1", [nordic, pause]))
    #expect(try await fetch(db, "0001")?.aliases == ["Nordic curl"])
    let seeded = try #require(try await fetch(db, "0002"))
    #expect(seeded.demoKind == .alias && seeded.demoRef == "hasaneyldrm:0043" && seeded.demoFiles.isEmpty)
}

@Test func seedingWhileSuspendedRollsBackAndSucceedsAfterResume() async throws {
    // Like the app: an on-disk DatabasePool (in-memory databases ignore suspension).
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    var config = Configuration()
    config.observesSuspensionNotifications = true
    let db = try AppDatabase(DatabasePool(
        path: folder.appending(path: "test.sqlite").path(percentEncoded: false), configuration: config))
    let lib = library("v1", [entry("0001", "Squat"), entry("0002", "Deadlift")])

    AppDatabase.suspend()
    await #expect { try await seed(db, lib) } throws: { AppDatabase.isSuspensionError($0) }
    AppDatabase.resume()
    #expect(try await db.exerciseCount() == 0)
    #expect(try await db.seededDatasetVersion() == nil)
    #expect(try await seed(db, lib) == SeedResult(inserted: 2))
}

@Test func observationEmitsAfterSeeding() async throws {
    let db = try AppDatabase.inMemory()
    var iterator = db.observeExercises().makeAsyncIterator()
    #expect(try await iterator.next()?.isEmpty == true)
    _ = try await seed(db, library("v1", [entry("0002", "b Deadlift"), entry("0001", "A Squat")]))
    #expect(try await iterator.next()?.map(\.name) == ["A Squat", "b Deadlift"])
}
