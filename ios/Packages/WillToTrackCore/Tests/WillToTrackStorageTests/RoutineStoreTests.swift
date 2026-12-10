import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let bench = Exercise(id: "hasaneyldrm:0025", name: "Barbell Bench Press", equipment: .barbell,
                             primaryMuscles: [.chest], source: "hasaneyldrm")
private let row = Exercise(id: "hasaneyldrm:0027", name: "Barbell Bent Over Row", equipment: .barbell,
                           primaryMuscles: [.upperBack], source: "hasaneyldrm")
private let plank = Exercise(id: "hasaneyldrm:0464", name: "Front Plank", equipment: .bodyweight,
                             primaryMuscles: [.abs], source: "hasaneyldrm")
private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func database() async throws -> AppDatabase {
    let db = try AppDatabase.inMemory()
    try await db.writer.write { db in
        for exercise in [bench, row, plank] { try exercise.insert(db) }
    }
    return db
}

/// "Push": bench 3 × 8–12 (rest 2:00), plank 2 × 45 s; routine rest 1:30.
private func pushDay(_ db: AppDatabase) async throws -> Routine {
    let draft = Routine(name: "  Push  ", restSeconds: 90)
    return try await db.saveRoutine(RoutineDetail(routine: draft, entries: [
        .init(item: RoutineItem(routineID: draft.id, exerciseID: bench.id, targetSets: 3,
                                repMin: 8, repMax: 12, restSeconds: 120), exercise: bench),
        .init(item: RoutineItem(routineID: draft.id, exerciseID: plank.id, targetSets: 2,
                                holdSeconds: 45, tracking: .duration), exercise: plank),
    ]), at: t0)
}

private func routines(_ db: AppDatabase) async throws -> [RoutineSummary] {
    var iterator = db.observeRoutines().makeAsyncIterator()
    return try await iterator.next() ?? []
}

@Test func savingARoutineStoresItsExercisesInOrder() async throws {
    let db = try await database()
    let push = try await pushDay(db)
    #expect(push.name == "Push")
    let summary = try #require(try await routines(db).first)
    #expect(summary.exerciseNames == ["Barbell Bench Press", "Front Plank"] && summary.totalSets == 5)

    // Edit: reorder, drop the plank, add rows.
    var detail = try #require(try await db.routine(id: push.id))
    detail.entries = [.init(item: RoutineItem(routineID: push.id, exerciseID: row.id), exercise: row),
                      detail.entries[0]]
    try await db.saveRoutine(detail)
    let saved = try #require(try await db.routine(id: push.id))
    #expect(saved.entries.map(\.exercise.name) == ["Barbell Bent Over Row", "Barbell Bench Press"])
    #expect(saved.entries.map(\.item.position) == [0, 1])
    #expect(saved.entries[1].item.repMin == 8 && saved.entries[1].item.restSeconds == 120)
    await #expect(throws: RoutineError.emptyName) {
        try await db.saveRoutine(RoutineDetail(routine: Routine(name: " "), entries: []))
    }
}

@Test func duplicateReorderAndDelete() async throws {
    let db = try await database()
    let push = try await pushDay(db)
    let copy = try await db.duplicateRoutine(id: push.id)
    #expect(copy.name == "Push (copy)" && copy.id != push.id)
    #expect(try await db.routine(id: copy.id)?.entries.count == 2)
    try await db.reorderRoutines([copy.id, push.id])
    #expect(try await routines(db).map(\.routine.name) == ["Push (copy)", "Push"])

    // Deleting a routine keeps the workouts done from it.
    let session = try await db.startRoutine(id: copy.id, at: t0)
    _ = try await db.finishWorkout(sessionID: session.id, at: t0)
    try await db.deleteRoutine(id: copy.id)
    #expect(try await routines(db).map(\.routine.name) == ["Push"])
    #expect(try await db.workout(sessionID: session.id)?.session.routineID == nil)
}

@Test func startingARoutineLoadsEveryExerciseWithTargets() async throws {
    let db = try await database()
    let push = try await pushDay(db)
    let session = try await db.startRoutine(id: push.id, at: t0)
    #expect(session.name == "Push" && session.routineID == push.id)
    let workout = try #require(try await db.activeWorkout())
    #expect(workout.entries.map(\.exercise.name) == ["Barbell Bench Press", "Front Plank"])
    #expect(workout.entries.map(\.sets.count) == [3, 2])
    #expect(workout.entries[0].item.targetRepMin == 8 && workout.entries[0].item.targetRepMax == 12)
    #expect(workout.entries[1].item.tracking == .duration && workout.entries[1].item.targetHoldSeconds == 45)
    await #expect(throws: WorkoutError.alreadyInProgress) { try await db.startRoutine(id: push.id) }

    // Rest: bench's own 2:00, plank falls back to the routine's 1:30.
    #expect(try await db.completeSet(id: workout.entries[0].sets[0].id, at: t0)
            == t0.addingTimeInterval(120))
    #expect(try await db.completeSet(id: workout.entries[1].sets[0].id, at: t0)
            == t0.addingTimeInterval(90))
}

@Test func routineSetsArePrefilledFromLastTimeWithWarmupsOnTop() {
    let last = [PreviousSet(setType: .warmup, reps: 10, weightKg: 40, durationSeconds: nil),
                PreviousSet(setType: .working, reps: 8, weightKg: 60, durationSeconds: nil),
                PreviousSet(setType: .working, reps: 7, weightKg: 60, durationSeconds: nil)]
    let sets = AppDatabase.routineSetTemplates(previous: last, targetSets: 3)
    #expect(sets.map(\.setType) == [.warmup, .working, .working, .working])
    #expect(sets.map(\.reps) == [10, 8, 7, 7])                       // 3rd copies the last
    #expect(AppDatabase.routineSetTemplates(previous: [], targetSets: 4).count == 4)
    #expect(AppDatabase.routineSetTemplates(previous: [], targetSets: nil).count == 1)
    #expect(AppDatabase.routineSetTemplates(previous: last, targetSets: 1).map(\.reps) == [10, 8])
}

@Test func saveWorkoutAsRoutineAndUpdateRoutine() async throws {
    let db = try await database()
    // Empty workout: bench 60×10, 60×8 (+ warm-up), rows 50×12.
    let session = try await db.startWorkout(at: t0)
    try await db.addExercises([bench.id, row.id], to: session.id)
    var workout = try #require(try await db.activeWorkout())
    try await db.addSet(to: workout.entries[0].item.id)
    try await db.addSet(to: workout.entries[0].item.id)
    workout = try #require(try await db.activeWorkout())
    let values: [(SetType, Int)] = [(.warmup, 15), (.working, 10), (.working, 8)]
    for (set, (type, reps)) in zip(workout.entries[0].sets, values) {
        var edited = set
        edited.setType = type
        edited.reps = reps
        edited.weightKg = 60
        try await db.updateSet(edited)
        try await db.completeSet(id: set.id, at: t0)
    }
    var rowSet = workout.entries[1].sets[0]
    rowSet.reps = 12
    try await db.updateSet(rowSet)
    try await db.completeSet(id: rowSet.id, at: t0)
    _ = try await db.finishWorkout(sessionID: session.id, at: t0.addingTimeInterval(1800))

    let routine = try await db.saveWorkoutAsRoutine(sessionID: session.id, name: "Upper")
    var detail = try #require(try await db.routine(id: routine.id))
    #expect(detail.entries.map(\.exercise.name) == ["Barbell Bench Press", "Barbell Bent Over Row"])
    #expect(detail.entries[0].item.targetSets == 2)                       // warm-up not counted
    #expect(detail.entries[0].item.repMin == 8 && detail.entries[0].item.repMax == 10)
    #expect(try await db.workout(sessionID: session.id)?.session.routineID == routine.id)

    // I set bench to 6–8 in the routine, then a workout from it adds planks and skips rows.
    detail.entries[0].item.repMin = 6
    detail.entries[0].item.repMax = 8
    try await db.saveRoutine(detail)
    let next = try await db.startRoutine(id: routine.id, at: t0.addingTimeInterval(86_400))
    try await db.addExercises([plank.id], to: next.id)
    let active = try #require(try await db.activeWorkout())
    try await db.removeExercise(sessionExerciseID: active.entries[1].item.id)   // rows
    for entry in try #require(try await db.activeWorkout()).entries {
        for set in entry.sets {
            var edited = set
            if entry.item.tracking == .duration { edited.durationSeconds = 50 } else { edited.reps = 7 }
            try await db.updateSet(edited)
            try await db.completeSet(id: set.id, at: t0)
        }
    }
    _ = try await db.finishWorkout(sessionID: next.id, at: t0.addingTimeInterval(90_000))
    try await db.updateRoutineFromWorkout(sessionID: next.id)
    let updated = try #require(try await db.routine(id: routine.id))
    #expect(updated.entries.map(\.exercise.name) == ["Barbell Bench Press", "Front Plank"])
    #expect(updated.entries[0].item.repMin == 6 && updated.entries[0].item.repMax == 8)  // kept
    #expect(updated.entries[1].item.holdSeconds == 50)
    await #expect(throws: RoutineError.notFromRoutine) {
        let empty = try await db.startWorkout(at: t0.addingTimeInterval(200_000))
        _ = try await db.finishWorkout(sessionID: empty.id, at: t0.addingTimeInterval(200_100))
        try await db.updateRoutineFromWorkout(sessionID: empty.id)
    }
}
