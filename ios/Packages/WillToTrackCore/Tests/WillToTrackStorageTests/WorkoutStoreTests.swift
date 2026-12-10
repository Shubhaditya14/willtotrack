import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let squat = Exercise(id: "hasaneyldrm:0043", name: "Barbell Full Squat", equipment: .barbell,
                             primaryMuscles: [.quads], secondaryMuscles: [.glutes],
                             demoKind: .datasetGIF, demoFiles: ["gv_0043.gif"],
                             thumbnail: "gv_0043_thumb.jpg", source: "hasaneyldrm", sourceID: "0043")
private let plank = Exercise(id: "hasaneyldrm:0464", name: "Front Plank", equipment: .bodyweight,
                             primaryMuscles: [.abs], source: "hasaneyldrm", sourceID: "0464")
private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func database() async throws -> AppDatabase {
    let db = try AppDatabase.inMemory()
    try await db.writer.write { db in
        try squat.insert(db)
        try plank.insert(db)
    }
    return db
}

private func active(_ db: AppDatabase) async throws -> ActiveWorkout {
    try #require(try await db.activeWorkout())
}

/// One finished workout: squat 60×8, 60×8, 65×6 (+ a warm-up 40×10 first) and one unticked set.
private func logPastSquats(_ db: AppDatabase) async throws {
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id], to: session.id)
    let item = try await active(db).entries[0].item
    for _ in 0..<4 { try await db.addSet(to: item.id) }   // 5 sets in total
    let sets = try await active(db).entries[0].sets
    let values: [(SetType, Double, Int)] = [(.warmup, 40, 10), (.working, 60, 8), (.working, 60, 8),
                                            (.working, 65, 6), (.working, 70, 3)]
    for (set, value) in zip(sets, values) {
        var edited = set
        (edited.setType, edited.weightKg, edited.reps) = value
        try await db.updateSet(edited)
    }
    for set in sets.prefix(4) { try await db.completeSet(id: set.id, at: t0.addingTimeInterval(600)) }
    _ = try await db.finishWorkout(sessionID: session.id, at: t0.addingTimeInterval(3600))
}

@Test func onlyOneWorkoutCanBeInProgress() async throws {
    let db = try await database()
    try await db.startWorkout(at: t0)
    await #expect(throws: WorkoutError.alreadyInProgress) { try await db.startWorkout() }
}

@Test func firstTimeExerciseGetsOneEmptySetAndSuggestedTracking() async throws {
    let db = try await database()
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id, plank.id], to: session.id)
    let entries = try await active(db).entries
    #expect(entries.map(\.exercise.name) == ["Barbell Full Squat", "Front Plank"])
    #expect(entries.map(\.item.tracking) == [.weightReps, .duration])
    #expect(entries[0].sets.count == 1 && entries[0].sets[0].reps == nil && entries[0].previous.isEmpty)
}

@Test func previousSetsComeFromTheLastFinishedSessionAndPrefillNewSets() async throws {
    let db = try await database()
    try await logPastSquats(db)
    let session = try await db.startWorkout(at: t0.addingTimeInterval(86_400))
    try await db.addExercises([squat.id], to: session.id)
    let entry = try await active(db).entries[0]
    // The unticked 70×3 set from last time doesn't count.
    let expected: [(SetType, Double?, Int?)] = [(.warmup, 40, 10), (.working, 60, 8),
                                                (.working, 60, 8), (.working, 65, 6)]
    #expect(entry.previous.map { "\($0.setType) \($0.weightKg ?? 0)×\($0.reps ?? 0)" }
            == expected.map { "\($0.0) \($0.1 ?? 0)×\($0.2 ?? 0)" })
    #expect(entry.sets.map(\.weightKg) == [40, 60, 60, 65] && entry.sets.allSatisfy { !$0.isCompleted })
    // A 5th set has no "previous": it copies the last set, as a working set.
    try await db.addSet(to: entry.item.id)
    let fifth = try await active(db).entries[0].sets[4]
    #expect(fifth.weightKg == 65 && fifth.reps == 6 && fifth.setType == .working)
}

@Test func previousIgnoresTheWorkoutInProgress() async throws {
    let db = try await database()
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id], to: session.id)
    let set = try await active(db).entries[0].sets[0]
    try await db.completeSet(id: set.id, at: t0)
    #expect(try await db.previousSets(exerciseID: squat.id, excludingSession: "other").isEmpty)
}

@Test func tickingASetRecordsEndOnlyAndStartsTheRestTimer() async throws {
    let db = try await database()
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id], to: session.id)
    let entry = try await active(db).entries[0]
    let done = t0.addingTimeInterval(120)
    let restEnd = try await db.completeSet(id: entry.sets[0].id, at: done)
    let set = try await active(db).entries[0].sets[0]
    #expect(set.endedAt == done && set.startedAt == nil)        // never guessed
    #expect(restEnd == done.addingTimeInterval(180))            // default 3:00
    #expect(try await active(db).session.restEndsAt == restEnd)

    try await db.addSet(to: entry.item.id)
    let second = try await active(db).entries[0].sets[1]
    try await db.startSet(id: second.id, at: done.addingTimeInterval(200))
    try await db.completeSet(id: second.id, at: done.addingTimeInterval(240))
    #expect(try await active(db).entries[0].sets[1].startedAt == done.addingTimeInterval(200))
}

@Test func aLateEditCannotUndoATick() async throws {
    let db = try await database()
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id], to: session.id)
    var stale = try await active(db).entries[0].sets[0]     // snapshot taken before the ✓
    try await db.completeSet(id: stale.id, at: t0)
    stale.weightKg = 80
    try await db.updateSet(stale)
    let set = try await active(db).entries[0].sets[0]
    #expect(set.isCompleted && set.weightKg == 80)
}

@Test func restTimerUsesExerciseThenGlobalDefault() async throws {
    #expect(RestTime.seconds(exercise: nil, routine: nil, global: nil) == 180)
    #expect(RestTime.seconds(exercise: nil, routine: nil, global: 120) == 120)
    #expect(RestTime.seconds(exercise: nil, routine: 150, global: 120) == 150)
    #expect(RestTime.seconds(exercise: 90, routine: 150, global: 120) == 90)

    let db = try await database()
    try await db.setDefaultRestSeconds(120)
    #expect(try await db.defaultRestSeconds() == 120)
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id], to: session.id)
    var entry = try await active(db).entries[0]
    #expect(try await db.completeSet(id: entry.sets[0].id, at: t0) == t0.addingTimeInterval(120))
    entry.item.restSeconds = 0                                     // rest "off" for this exercise
    try await db.updateSessionExercise(entry.item)
    try await db.addSet(to: entry.item.id)
    #expect(try await db.completeSet(id: try await active(db).entries[0].sets[1].id, at: t0) == nil)
}

@Test func finishingDropsUntickedSetsAndSummarises() async throws {
    let db = try await database()
    try await logPastSquats(db)
    let past = try #require(try await db.workout(sessionID: try await recentID(db)))
    #expect(past.entries.count == 1 && past.entries[0].sets.count == 4)       // 70×3 dropped
    let summary = WorkoutSummary(start: past.session.startedAt, end: past.session.endedAt!,
                                 sets: past.entries.flatMap(\.sets))
    #expect(summary.volumeKg == 60 * 8 + 60 * 8 + 65 * 6)                    // warm-up excluded
    #expect(summary.completedSets == 4 && summary.duration == 3600)
}

@Test func finishingRemovesExercisesWithNoCompletedSet() async throws {
    let db = try await database()
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id, plank.id], to: session.id)
    let squatSet = try await active(db).entries[0].sets[0]
    try await db.completeSet(id: squatSet.id, at: t0)
    let summary = try await db.finishWorkout(sessionID: session.id, at: t0.addingTimeInterval(60),
                                             sessionRPE: 7)
    #expect(summary.exerciseCount == 1 && summary.completedSets == 1)
    let saved = try #require(try await db.workout(sessionID: session.id))
    #expect(saved.entries.map(\.exercise.name) == ["Barbell Full Squat"])
    #expect(saved.session.sessionRPE == 7 && saved.session.restEndsAt == nil)
    #expect(try await db.activeWorkout() == nil)
}

@Test func assistedSetsDontAddNegativeVolume() {
    let sets = [SetLog(sessionID: "s", sessionExerciseID: "e", exerciseID: "x", position: 0,
                       reps: 8, weightKg: -20, endedAt: t0),
                SetLog(sessionID: "s", sessionExerciseID: "e", exerciseID: "x", position: 1,
                       reps: 8, weightKg: 10, endedAt: t0)]
    #expect(WorkoutSummary(start: t0, end: t0, sets: sets).volumeKg == 80)
}

@Test func discardDeletesTheWholeWorkout() async throws {
    let db = try await database()
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id], to: session.id)
    try await db.discardWorkout(sessionID: session.id)
    let counts = try await db.writer.read { db in
        try ["workout_session", "session_exercise", "set_log"].map {
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \($0)") ?? -1
        }
    }
    #expect(counts == [0, 0, 0])
}

@Test func deletingAndMovingKeepPositionsContiguous() async throws {
    let db = try await database()
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([squat.id, plank.id], to: session.id)
    var entry = try await active(db).entries[0]
    try await db.addSet(to: entry.item.id)
    try await db.addSet(to: entry.item.id)
    entry = try await active(db).entries[0]
    try await db.deleteSet(id: entry.sets[1].id)
    #expect(try await active(db).entries[0].sets.map(\.position) == [0, 1])
    try await db.moveExercise(sessionExerciseID: entry.item.id, by: 1)
    #expect(try await active(db).entries.map(\.exercise.name) == ["Front Plank", "Barbell Full Squat"])
    #expect(try await active(db).entries.map(\.item.position) == [0, 1])
}

@Test func everyChangeSurvivesAForceQuit() async throws {
    // Real on-disk database: write, drop every reference (like the app being killed), reopen.
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    do {
        let db = try AppDatabase.open(inGroupContainer: folder, observesSuspension: false)
        try await db.writer.write { db in try squat.insert(db) }
        let session = try await db.startWorkout(at: t0)
        try await db.addExercises([squat.id], to: session.id)
        var set = try await active(db).entries[0].sets[0]
        set.weightKg = 100
        set.reps = 5
        set.rpe = 8.5
        try await db.updateSet(set)
        try await db.completeSet(id: set.id, at: t0.addingTimeInterval(90))
    }
    let reopened = try AppDatabase.open(inGroupContainer: folder, observesSuspension: false)
    let set = try await active(reopened).entries[0].sets[0]
    #expect(set.weightKg == 100 && set.reps == 5 && set.rpe == 8.5)
    #expect(set.endedAt == t0.addingTimeInterval(90))
    #expect(try await active(reopened).session.restEndsAt == t0.addingTimeInterval(270))
}

@Test func customExerciseInheritsFromItsBaseAndSurvivesReseeding() async throws {
    let db = try await database()
    let custom = try await db.createCustomExercise(name: "  Zercher RDL ", basedOn: squat.id)
    #expect(custom.name == "Zercher RDL" && custom.isCustom && custom.id.hasPrefix("custom:"))
    #expect(custom.primaryMuscles == [.quads] && custom.secondaryMuscles == [.glutes])
    #expect(custom.equipment == .barbell && custom.demoKind == .alias && custom.demoRef == squat.id)
    #expect(custom.thumbnail == "gv_0043_thumb.jpg")
    await #expect(throws: WorkoutError.nameTaken("zercher rdl")) {
        try await db.createCustomExercise(name: "zercher rdl", basedOn: squat.id)
    }
    await #expect(throws: WorkoutError.emptyName) {
        try await db.createCustomExercise(name: "  ", basedOn: squat.id)
    }
    // Reseeding a new library version (which doesn't contain it) leaves it alone.
    let library = ExerciseLibraryFile(datasetVersion: "v9", muscles: Muscle.allCases,
                                      attributions: [], exercises: [])
    _ = try await db.writer.write { try db.seedExercises(library, $0) }
    #expect(try await db.exercise(id: custom.id) == custom)
}

@Test func recentExercisesAreOrderedByLastUse() async throws {
    let db = try await database()
    try await logPastSquats(db)
    #expect(try await db.recentExerciseIDs() == [squat.id])
}

private func recentID(_ db: AppDatabase) async throws -> String {
    var iterator = db.observeRecentSessions().makeAsyncIterator()
    return try #require(try await iterator.next()?.first?.id)
}

@Test func countedMuscleSetsSkipWarmupsAndUntickedSetsAndRespectTheWeek() async throws {
    let db = try await database()
    try await logPastSquats(db)          // warm-up + 3 working ticked (+ 1 unticked, dropped)
    var iterator = db.observeCountedMuscleSets(from: t0, to: t0.addingTimeInterval(7 * 86_400))
        .makeAsyncIterator()
    let week = try #require(try await iterator.next())
    #expect(week.count == 3)
    #expect(week.allSatisfy { $0.primary == [.quads] && $0.secondary == [.glutes] })
    var later = db.observeCountedMuscleSets(from: t0.addingTimeInterval(86_400),
                                            to: t0.addingTimeInterval(8 * 86_400)).makeAsyncIterator()
    #expect(try await later.next()?.isEmpty == true)

    let past = try #require(try await db.workout(sessionID: try await recentID(db)))
    #expect(past.countedMuscleSets.count == 3)
    #expect(MuscleGroup.of(.lats) == .back && MuscleGroup.of(.adductors) == .quads)
    #expect(Set(MuscleGroup.allCases.flatMap(\.muscles)) == Set(Muscle.allCases))
}

@Test func workoutMetricsAreReplacedNotDuplicatedAndFeedTheExerciseHistory() async throws {
    let db = try await database()
    try await logPastSquats(db)
    let sessionID = try await recentID(db)
    let sets = try #require(try await db.workout(sessionID: sessionID)).entries[0].sets
    func save(cost: Double) async throws {
        try await db.saveWorkoutMetrics(
            SessionMetricsRow(sessionID: sessionID, hkWorkoutUUID: "HK-1", hrTrimp: 40, hrMinutes: 50,
                              hrCoverage: 0.9, srpeLoad: nil, hrRestBPM: 55, hrMaxBPM: 190,
                              hrMaxSource: "observed", sex: "male", computedAt: t0, algoVersion: 1),
            sets: sets.enumerated().map { index, set in
                SetMetricsRow(setID: set.id, hrRise: index == 0 ? nil : 30, hrCost: index == 0 ? nil : cost,
                              hrr60: nil, drift: nil, baselineBPM: nil, peakBPM: nil, samples: 10,
                              quality: index == 0 ? "no_start" : nil, computedAt: t0, algoVersion: 1)
            })
    }
    try await save(cost: 0.2)
    try await save(cost: 0.3)
    let (session, perSet) = try await db.workoutMetrics(sessionID: sessionID)
    #expect(session?.hrTrimp == 40 && perSet.count == sets.count)
    #expect(perSet[sets[0].id]?.quality == "no_start" && perSet[sets[1].id]?.hrCost == 0.3)
    #expect(try await db.setCostHistory(exerciseID: squat.id) == [0.3, 0.3, 0.3])   // low-quality excluded
    #expect(try await db.workout(sessionID: sessionID)?.session.hkWorkoutUUID == "HK-1")
}
