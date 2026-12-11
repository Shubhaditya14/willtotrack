import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let utc: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

/// Thursday 2026-12-10 19:00 UTC (after 14:00, so the journal check-in day is today).
private let now = utc.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 19))!

private func at(daysAgo: Int, hour: Int, minute: Int = 0) -> Date {
    utc.date(byAdding: .day, value: -daysAgo, to: utc.date(bySettingHour: hour, minute: minute, second: 0, of: now)!)!
}

@Test func snapshotFileRoundTripsWithSnakeCaseKeys() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let snapshot = WidgetSnapshot.sample(now: Date(timeIntervalSince1970: 1_800_000_000))
    try AppDatabase.writeWidgetSnapshot(snapshot, inGroupContainer: folder)
    #expect(AppDatabase.readWidgetSnapshot(inGroupContainer: folder) == snapshot)
    let text = try String(contentsOf: WidgetSnapshot.url(in: folder), encoding: .utf8)
    #expect(text.contains("\"updated_at\"") && text.contains("\"usual_start_minute\"") && text.contains("\"calibrating_remaining\""))
}

@Test func emptyDatabaseGivesACalibratingSnapshot() async throws {
    let db = try AppDatabase.inMemory()
    let s = try await db.widgetSnapshot(now: now, calendar: utc)
    #expect(s.recovery.value == nil && s.recovery.calibratingRemaining == 14 && s.updatedAt == nil)
    #expect(s.routine == nil && s.hrv.flag == nil && s.status.hasPrefix("Open WillToTrack"))
    #expect(s.isStale(at: now) && s.date == "2026-12-10")
}

@Test func snapshotReadsTodayAndTheJournal() async throws {
    let db = try AppDatabase.inMemory()
    try await db.ensureDefaultJournalItems(at: now)
    let computed = now.addingTimeInterval(-3600)
    try await db.saveDailyMetrics([DailyMetrics(date: "2026-12-09", recovery: 40),
                                   DailyMetrics(date: "2026-12-10", rhr: 52, rhrBaseline: 53, hrvLower: 3.9, hrvFlag: 1,
                                                recovery: 81, strainScore: 35, sleepScore: 97, computedAt: computed)],
                                  loads: [], loadsFrom: "2026-12-10")
    try await db.logJournalYes(key: "creatine", date: "2026-12-10", at: now)
    let s = try await db.widgetSnapshot(now: now, calendar: utc)
    #expect(s.date == "2026-12-10" && s.recovery.value == 81 && s.strain.value == 35 && s.sleep.value == 97)
    #expect(s.updatedAt == computed && !s.isStale(at: now) && s.hrv.text == "HRV above normal")
    #expect(s.journal.date == "2026-12-10" && s.journal.answered == 1 && s.journal.total > 1)
    #expect(s.journal.toggles.first?.key == "creatine" && s.journal.toggles.first?.done == true)
    #expect(s.journal.toggles.allSatisfy { !$0.name.isEmpty })
    // Optimistic tick from a widget button.
    let ticked = s.settingToggle(id: s.journal.toggles[1].id, done: true)
    #expect(ticked.journal.answered == 2 && ticked.journal.toggles[1].done)
    #expect(ticked.settingToggle(id: s.journal.toggles[1].id, done: true) == ticked)   // idempotent
}

@Test func routineHintPicksTodayElseTheNextInOrder() async throws {
    let db = try AppDatabase.inMemory()
    try await db.writer.write { db in
        for (i, name) in ["Push A", "Pull A", "Legs"].enumerated() {
            try Routine(id: "R\(i)", name: name, position: i, createdAt: now, updatedAt: now).insert(db)
        }
        // Push A two Thursdays at ~18:00 → usual start 18:00 on Thursdays; Pull A yesterday at 07:00.
        try WorkoutSession(id: "S1", startedAt: at(daysAgo: 14, hour: 18), endedAt: at(daysAgo: 14, hour: 19), routineID: "R0").insert(db)
        try WorkoutSession(id: "S2", startedAt: at(daysAgo: 7, hour: 18, minute: 10), endedAt: at(daysAgo: 7, hour: 19), routineID: "R0").insert(db)
        try WorkoutSession(id: "S3", startedAt: at(daysAgo: 1, hour: 7), endedAt: at(daysAgo: 1, hour: 8), routineID: "R1").insert(db)
    }
    var hint = try #require(try await db.widgetSnapshot(now: now, calendar: utc).routine)
    #expect(hint.name == "Legs" && !hint.doneToday && hint.usualStartMinute == 18 * 60 + 5)
    try await db.writer.write { db in
        try WorkoutSession(id: "S4", startedAt: at(daysAgo: 0, hour: 17), endedAt: at(daysAgo: 0, hour: 18), routineID: "R2").insert(db)
    }
    hint = try #require(try await db.widgetSnapshot(now: now, calendar: utc).routine)
    #expect(hint.name == "Legs" && hint.doneToday)
}

@Test func usualStartMinutePrefersTheSameWeekday() {
    let thursdays = [at(daysAgo: 7, hour: 18), at(daysAgo: 14, hour: 19)]
    #expect(RoutineTiming.usualStartMinute(starts: thursdays, on: now, calendar: utc) == 18 * 60 + 30)
    let mixed = [at(daysAgo: 1, hour: 7), at(daysAgo: 2, hour: 8), at(daysAgo: 3, hour: 9), at(daysAgo: 7, hour: 18)]
    #expect(RoutineTiming.usualStartMinute(starts: mixed, on: now, calendar: utc) == 8 * 60 + 30)   // only 1 Thursday → all 4
    #expect(RoutineTiming.usualStartMinute(starts: [at(daysAgo: 60, hour: 18)], on: now, calendar: utc) == nil)
}

@Test func timelinePlanCoversStaleMidnightAndTheGymWindow() {
    let morning = utc.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
    var s = WidgetSnapshot.sample(updatedAgo: 30 * 60, now: morning)   // Push A usually at 18:00
    let entries = WidgetTimelinePlan.entries(for: s, now: morning, calendar: utc)
    let hours = entries.map { utc.dateComponents([.day, .hour, .minute], from: $0.date) }.map { "\($0.day!) \($0.hour!):\($0.minute!)" }
    #expect(hours == ["10 9:0", "10 11:30", "10 17:0", "10 18:30", "11 0:0"])
    #expect(entries.map(\.relevance) == [0.1, 0.1, 1, 0.1, 0.1] && entries[2].relevanceDuration == 90 * 60)
    s.routine?.doneToday = true
    #expect(WidgetTimelinePlan.entries(for: s, now: morning, calendar: utc).allSatisfy { $0.relevance < 1 })
    // Inside the window right now → the first entry is relevant.
    let six = utc.date(bySettingHour: 17, minute: 45, second: 0, of: now)!
    #expect(WidgetTimelinePlan.entries(for: WidgetSnapshot.sample(now: six), now: six, calendar: utc).first?.relevance == 1)
}
