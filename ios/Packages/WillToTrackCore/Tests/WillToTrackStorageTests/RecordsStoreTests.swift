import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let bench = Exercise(id: "R:bench", name: "Barbell Bench Press", equipment: .barbell, primaryMuscles: [.chest], source: "test")
private let plank = Exercise(id: "R:plank", name: "Front Plank", equipment: .bodyweight, primaryMuscles: [.abs], source: "test")
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func database() async throws -> AppDatabase {
    let db = try AppDatabase.inMemory()
    try await db.writer.write { db in for e in [bench, plank] { try e.insert(db) } }
    return db
}

/// A finished bench workout on day `d`: sets (kg, reps, warm-up?), each completed.
@discardableResult
private func workout(_ db: AppDatabase, day d: Int, _ sets: [(Double, Int, Bool)]) async throws -> String {
    let start = t0.addingTimeInterval(Double(d) * 86_400)
    let session = try await db.startWorkout(at: start)
    try await db.addExercises([bench.id], to: session.id)
    var w = try #require(try await db.workout(sessionID: session.id))
    let item = w.entries[0].item
    while w.entries[0].sets.count < sets.count {
        try await db.addSet(to: item.id)
        w = try #require(try await db.workout(sessionID: session.id))
    }
    for (i, (kg, reps, warmup)) in sets.enumerated() {
        var set = w.entries[0].sets[i]
        set.weightKg = kg
        set.reps = reps
        set.setType = warmup ? .warmup : .working
        try await db.updateSet(set)
        try await db.completeSet(id: set.id, at: start.addingTimeInterval(Double(i + 1) * 120))
    }
    _ = try await db.finishWorkout(sessionID: session.id, at: start.addingTimeInterval(3600))
    return session.id
}

@Test func prsAppearLiveAndOnlyAfterTheBaseline() async throws {
    let db = try await database()
    let first = try await workout(db, day: 0, [(40, 10, true), (60, 8, false), (70, 5, false)])
    #expect(try await db.records(sessionID: first).isEmpty)                     // baseline
    // In progress: completing a 75 kg set gives a PR before the workout ends.
    let session = try await db.startWorkout(at: t0.addingTimeInterval(86_400))
    try await db.addExercises([bench.id], to: session.id)
    var set = try #require(try await db.workout(sessionID: session.id)?.entries[0].sets[0])
    #expect(set.setType == .warmup)                     // pre-filled from last time's warm-up…
    try await db.completeSet(id: set.id, at: t0.addingTimeInterval(86_400 + 30))
    #expect(try await db.records(sessionID: session.id).isEmpty)                 // …which never counts
    try await db.uncompleteSet(id: set.id)
    set.weightKg = 75
    set.reps = 3
    set.setType = .working
    try await db.updateSet(set)
    try await db.completeSet(id: set.id, at: t0.addingTimeInterval(86_400 + 60))
    let live = try await db.records(sessionID: session.id).map(\.record.kind)
    // 75 kg beats 70 kg; e1RM 75 × 3 = 82.5 beats 70 × 5 = 81.7; 225 kg set volume < 350; no reps at 75 before.
    #expect(Set(live) == [.heaviestWeight, .e1rm])
}

@Test func editingAndDeletingPastSessionsRecomputesLaterPRs() async throws {
    let db = try await database()
    try await workout(db, day: 0, [(60, 5, false)])
    let middle = try await workout(db, day: 1, [(70, 5, false)])
    let last = try await workout(db, day: 2, [(75, 5, false)])
    #expect(try await db.records(sessionID: last).contains { $0.record.kind == .heaviestWeight && $0.record.previousValue == 70 })
    // Edit the middle session to 80 kg: the last one is no longer a heaviest-weight PR.
    var set = try #require(try await db.workout(sessionID: middle)?.entries[0].sets[0])
    set.weightKg = 80
    try await db.updateSet(set)
    #expect(!(try await db.records(sessionID: last)).contains { $0.record.kind == .heaviestWeight })
    #expect(try await db.records(sessionID: middle).first { $0.record.kind == .heaviestWeight }?.record.value == 80)
    // Delete it: the last one is a PR again (over 60).
    try await db.deleteSession(id: middle)
    #expect(try await db.records(sessionID: last).first { $0.record.kind == .heaviestWeight }?.record.previousValue == 60)
    // Add a set to a past session (editing history).
    let entry = try #require(try await db.workout(sessionID: last)?.entries[0])
    try await db.addCompletedSet(to: entry.item.id)
    #expect(try await db.workout(sessionID: last)?.entries[0].sets.filter(\.isCompleted).count == 2)
    let history = try await db.exerciseHistory(exerciseID: bench.id)
    #expect(history.map(\.topWeightKg) == [75, 60] && history.first?.volumeKg == 750)
    let bests = try #require(try await db.exerciseBests(exerciseID: bench.id))
    #expect(bests.bests.first { $0.kind == .heaviestWeight }?.value == 75)
}

@Test func trophiesCountWorkoutsAndBodyweight() async throws {
    let db = try await database()
    try await workout(db, day: 0, [(80, 5, false)])
    var ids = try await db.writer.read { db in try String.fetchAll(db, sql: "SELECT id FROM award") }
    #expect(ids == ["first_workout"])
    try await db.setBodyweightKg(80)
    ids = try await db.writer.read { db in try String.fetchAll(db, sql: "SELECT id FROM award ORDER BY id") }
    #expect(ids == ["bw_bench_1.0", "first_workout"])
    #expect(try await db.trophyProgress(now: t0)["sessions"] == 1)
    try await db.setBodyweightKg(nil)
    #expect(try await db.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM award") } == 1)
}

@Test func migrationBackfillsRecordsFromExistingHistory() async throws {
    let db = try await database()
    try await workout(db, day: 0, [(60, 5, false)])
    let second = try await workout(db, day: 1, [(65, 5, false)])
    try await db.writer.write { db in try db.execute(sql: "DELETE FROM personal_record; DELETE FROM award") }
    try await db.writer.write { db in try AppDatabase.rebuildRecords(db) }
    #expect(try await db.records(sessionID: second).contains { $0.record.kind == .heaviestWeight })
    #expect(try await db.writer.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM award") } == 1)
}
