import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// A routine with two exercises and a finished phone workout to pre-fill from.
private func seeded() async throws -> (AppDatabase, [String]) {
    let db = try AppDatabase.inMemory()
    let exercises = ["W:1", "W:2"]
    try await db.writer.write { db in
        try Exercise(id: exercises[0], name: "Bench Press", equipment: .barbell, primaryMuscles: [.chest], source: "test").insert(db)
        try Exercise(id: exercises[1], name: "Lateral Raise", equipment: .dumbbell, primaryMuscles: [.chest], source: "test").insert(db)
        try Routine(id: "R", name: "Push A", restSeconds: 120, position: 0, createdAt: t0, updatedAt: t0).insert(db)
        try RoutineItem(routineID: "R", exerciseID: exercises[0], position: 0, targetSets: 3, repMin: 6, repMax: 8).insert(db)
        try RoutineItem(routineID: "R", exerciseID: exercises[1], position: 1, targetSets: 2, restSeconds: 90).insert(db)
        let old = WorkoutSession(id: "OLD", startedAt: t0.addingTimeInterval(-86_400), endedAt: t0.addingTimeInterval(-82_800))
        try old.insert(db)
        let item = SessionExercise(sessionID: "OLD", exerciseID: exercises[0], position: 0, tracking: .weightReps)
        try item.insert(db)
        for n in 0..<2 {
            try SetLog(sessionID: "OLD", sessionExerciseID: item.id, exerciseID: exercises[0], position: n, reps: 8 - n,
                       weightKg: 60, endedAt: t0.addingTimeInterval(-86_000 + Double(n) * 200)).insert(db)
        }
    }
    return (db, exercises)
}

@Test func watchRoutinesArePrefilledFromLastTime() async throws {
    let (db, _) = try await seeded()
    let routine = try #require(try await db.watchRoutines().first)
    #expect(routine.name == "Push A" && routine.exercises.count == 2)
    let bench = routine.exercises[0]
    #expect(bench.sets.map(\.weightKg) == [60, 60, 60] && bench.sets.map(\.reps) == [8, 7, 7])   // 3rd copies the last
    #expect(bench.restSeconds == 120 && routine.exercises[1].restSeconds == 90 && bench.targetRepMin == 6)
}

@Test func watchWorkoutStateMachine() async throws {
    let (db, _) = try await seeded()
    let routine = try #require(try await db.watchRoutines().first)
    var w = WatchWorkoutState.start(routine, at: t0)
    #expect(w.session.source == .watch && w.cursor == .init(exercise: 0, set: 0) && w.totalSets == 5)
    w.startSet(at: t0.addingTimeInterval(10))
    w.setWeight(62.5)                                    // later open sets at 60 follow
    #expect(w.exercises[0].sets.map(\.weightKg) == [62.5, 62.5, 62.5])
    w.completeSet(at: t0.addingTimeInterval(40))
    #expect(w.exercises[0].sets[0].startedAt == t0.addingTimeInterval(10) && w.exercises[0].sets[0].endedAt == t0.addingTimeInterval(40))
    #expect(w.restEndsAt == t0.addingTimeInterval(160) && w.cursor == .init(exercise: 0, set: 1))
    w.setRPE(8, setID: w.exercises[0].sets[0].id)
    w.startSet(at: t0.addingTimeInterval(170))
    #expect(w.restEndsAt == nil)
    w.select(exercise: 1)
    w.completeSet(at: t0.addingTimeInterval(200))
    #expect(w.cursor == .init(exercise: 1, set: 1))
    w.addSet()
    #expect(w.exercises[1].sets.count == 3)
    let before = w.revision
    w.finish(at: t0.addingTimeInterval(900), sessionRPE: 7, hkWorkoutUUID: "HK-9")
    #expect(w.revision == before + 1 && w.isFinished && w.cursor == nil)
    #expect(w.exercises.map { $0.sets.count } == [1, 1] && w.session.hkWorkoutUUID == "HK-9" && w.session.sessionRPE == 7)

    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try w.save(to: url)
    #expect(WatchWorkoutState.load(from: url) == w)
}

@Test func applyingWatchWorkoutsIsIdempotentAndOrdered() async throws {
    let (db, _) = try await seeded()
    let routine = try #require(try await db.watchRoutines().first)
    var w = WatchWorkoutState.start(routine, at: t0)
    w.completeSet(at: t0.addingTimeInterval(30))
    let early = w.payload
    #expect(try await db.applyWatchWorkout(early) == .applied(finished: false))
    #expect(try await db.applyWatchWorkout(early) == .ignored)                        // retry: no-op
    #expect(try await db.activeWorkout() == nil)                                      // not the phone's workout
    w.completeSet(at: t0.addingTimeInterval(200))
    w.finish(at: t0.addingTimeInterval(600), sessionRPE: 6, hkWorkoutUUID: nil)
    #expect(try await db.applyWatchWorkout(w.payload) == .applied(finished: true))
    #expect(try await db.applyWatchWorkout(early) == .ignored)                        // late old revision
    let stored = try #require(try await db.workout(sessionID: w.session.id))
    #expect(stored.session.source == .watch && stored.session.endedAt != nil && stored.session.sessionRPE == 6)
    #expect(stored.entries.flatMap(\.sets).count == 2 && stored.entries.count == 1)  // unticked sets gone
    #expect(try await db.watchWorkoutAcks()[w.session.id] == w.revision)
    #expect(try await db.watchSessionsNeedingCost(since: t0) == [w.session.id])
    var gone = w.payload
    gone.revision += 1
    gone.discarded = true
    #expect(try await db.applyWatchWorkout(gone) == .discarded)
    #expect(try await db.workout(sessionID: w.session.id) == nil)
}
