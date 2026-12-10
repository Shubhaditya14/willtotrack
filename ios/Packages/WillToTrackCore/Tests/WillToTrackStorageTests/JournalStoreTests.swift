import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func entries(_ db: AppDatabase, _ date: String) async throws -> [String: JournalEntry] {
    var iterator = db.observeJournalEntries(date: date).makeAsyncIterator()
    return try await iterator.next() ?? [:]
}

private func item(_ db: AppDatabase, _ key: String) async throws -> JournalItem {
    try #require(try await db.journalItems().first { $0.key == key })
}

@Test func defaultItemsAreAddedOnceAndArchivingSticks() async throws {
    let db = try AppDatabase.inMemory()
    try await db.ensureDefaultJournalItems(at: t0)
    try await db.ensureDefaultJournalItems(at: t0)
    let items = try await db.journalItems()
    #expect(items.map(\.key) == ["creatine", "last_meal", "last_caffeine", "alcohol", "screens_in_bed",
                                 "stretching", "morning_sunlight", "stress", "soreness"])
    #expect(items.map(\.position) == Array(0..<9))
    let creatine = try await item(db, "creatine")
    #expect(!creatine.insightsEnabled)                         // consistency only, never correlated
    try await db.setJournalItemArchived(id: creatine.id, archived: true)
    try await db.ensureDefaultJournalItems(at: t0)
    #expect(try await db.journalItems().count == 9)
    #expect(try await item(db, "creatine").active == false)
}

@Test func myEntryAlwaysBeatsAHealthPrefill() async throws {
    let db = try AppDatabase.inMemory()
    try await db.ensureDefaultJournalItems(at: t0)
    let alcohol = try await item(db, "alcohol"), caffeine = try await item(db, "last_caffeine")
    let day = "2026-12-10"
    try await db.applyJournalHealthPrefill([JournalEntry(date: day, itemID: alcohol.id, valueNum: 2),
                                            JournalEntry(date: day, itemID: caffeine.id, valueTime: "15:10")])
    #expect(try await entries(db, day)[alcohol.id]?.source == .health)
    try await db.setJournalEntry(JournalEntry(date: day, itemID: alcohol.id, valueNum: 1, source: .health))
    try await db.applyJournalHealthPrefill([JournalEntry(date: day, itemID: alcohol.id, valueNum: 3),
                                            JournalEntry(date: day, itemID: caffeine.id, valueTime: "16:00")])
    let saved = try await entries(db, day)
    #expect(saved[alcohol.id]?.valueNum == 1 && saved[alcohol.id]?.source == .manual)   // mine kept
    #expect(saved[caffeine.id]?.valueTime == "16:00" && saved[caffeine.id]?.source == .health)
}

@Test func sameAsYesterdayFillsOnlyEmptyActiveItems() async throws {
    let db = try AppDatabase.inMemory()
    try await db.ensureDefaultJournalItems(at: t0)
    let creatine = try await item(db, "creatine"), stress = try await item(db, "stress")
    let stretching = try await item(db, "stretching")
    try await db.setJournalEntry(JournalEntry(date: "2026-12-09", itemID: creatine.id, valueBool: true))
    try await db.setJournalEntry(JournalEntry(date: "2026-12-09", itemID: stress.id, valueNum: 2))
    try await db.setJournalEntry(JournalEntry(date: "2026-12-09", itemID: stretching.id, valueBool: true))
    try await db.setJournalEntry(JournalEntry(date: "2026-12-10", itemID: stress.id, valueNum: 4))
    try await db.setJournalItemArchived(id: stretching.id, archived: true)
    #expect(try await db.fillJournalFromPreviousDay(date: "2026-12-10") == 1)
    let today = try await entries(db, "2026-12-10")
    #expect(today[creatine.id]?.valueBool == true && today[stress.id]?.valueNum == 4)  // existing kept
    #expect(today[stretching.id] == nil)
}

@Test func logCreatineFromTheNotification() async throws {
    let db = try AppDatabase.inMemory()
    try await db.ensureDefaultJournalItems(at: t0)
    try await db.logJournalYes(key: "creatine", date: "2026-12-10")
    #expect(try await entries(db, "2026-12-10")[try await item(db, "creatine").id]?.valueBool == true)
}

@Test func archivedItemsKeepTheirHistory() async throws {
    let db = try AppDatabase.inMemory()
    let mine = JournalItem(name: "  Cold shower ", kind: .bool)
    try await db.saveJournalItem(mine, at: t0)
    try await db.setJournalEntry(JournalEntry(date: "2026-12-01", itemID: mine.id, valueBool: true))
    try await db.setJournalItemArchived(id: mine.id, archived: true)
    #expect(try await db.journalEntries().count == 1)
    let saved = try #require(try await db.journalItems().first)
    #expect(saved.name == "Cold shower" && saved.createdAt == t0 && !saved.active)
    await #expect(throws: JournalError.emptyName) {
        try await db.saveJournalItem(JournalItem(name: " ", kind: .note))
    }
}

@Test func insightGroupsFollowEachKindsRule() {
    let meal = JournalItem(name: "Last meal", kind: .time, insightThreshold: 22 * 60)
    func day(_ time: String? = nil, _ num: Double? = nil, _ bool: Bool? = nil) -> JournalEntry {
        JournalEntry(date: "d", itemID: "i", valueBool: bool, valueTime: time, valueNum: num)
    }
    #expect(meal.isYes(day("21:59")) == false && meal.isYes(day("22:00")) == true)
    #expect(meal.isYes(day("00:30")) == true)                   // after midnight = late
    #expect(meal.isYes(day()) == nil)
    let alcohol = JournalItem(name: "Alcohol", kind: .amount, insightThreshold: 0)
    #expect(alcohol.isYes(day(nil, 0)) == false && alcohol.isYes(day(nil, 1)) == true)
    let stress = JournalItem(name: "Stress", kind: .rating, insightThreshold: 4)
    #expect(stress.isYes(day(nil, 3)) == false && stress.isYes(day(nil, 4)) == true)
    #expect(JournalItem(name: "n", kind: .note).isYes(JournalEntry(date: "d", itemID: "i", valueText: "x")) == nil)
    #expect(JournalItem(name: "b", kind: .bool).isYes(day(nil, nil, false)) == false)
}

@Test func journalDaysAndTheDefaultCheckInDate() {
    #expect(JournalDay.number("1970-01-02") == 1)
    #expect(JournalDay.string(number: JournalDay.number("2026-12-10")!) == "2026-12-10")
    #expect(JournalDay.adding(-1, to: "2026-03-01") == "2026-02-28")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
    let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!
    let afternoon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 14))!
    #expect(JournalDay.defaultCheckIn(now: morning, calendar: calendar) == "2026-12-09")
    #expect(JournalDay.defaultCheckIn(now: afternoon, calendar: calendar) == "2026-12-10")
    #expect(JournalDay.minutes("22:30") == 1350 && JournalDay.minutes("25:00") == nil)
    #expect(JournalDay.time(minutes: 1350) == "22:30")
}
