import Foundation
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

@Test func watchTogglesApplyToTheDatabaseLastOneWins() async throws {
    let db = try AppDatabase.inMemory()
    try await db.ensureDefaultJournalItems(at: t0)
    let creatine = try #require(try await db.journalItems().first { $0.key == "creatine" })
    try await db.applyJournalToggles([
        PendingJournalToggle(itemID: creatine.id, done: false, date: "2027-01-15", at: t0.addingTimeInterval(60)),
        PendingJournalToggle(itemID: creatine.id, done: true, date: "2027-01-15", at: t0),
        PendingJournalToggle(itemID: "deleted-item", done: true, date: "2027-01-15", at: t0),
    ])
    #expect(try await db.journalEntries().isEmpty)   // ticked, then unticked a minute later
    try await db.applyJournalToggles([PendingJournalToggle(itemID: creatine.id, done: true, date: "2027-01-15", at: t0)])
    #expect(try await db.journalEntries().map(\.valueBool) == [true])
}

@Test func pendingWatchTicksSurviveAnOlderSnapshotUntilConfirmed() throws {
    let snapshot = WidgetSnapshot.sample(now: t0)          // creatine not done
    let tick = PendingJournalToggle(itemID: "J1", done: true, date: snapshot.journal.date, at: t0)
    let other = PendingJournalToggle(itemID: "J2", done: true, date: "1999-01-01", at: t0)   // other day: ignored
    let merged = JournalToggleQueue.applying([tick, other], to: snapshot)
    #expect(merged.journal.toggles.first?.done == true && merged.journal.answered == snapshot.journal.answered + 1)
    #expect(merged.journal.toggles[1].done == false)
    #expect(JournalToggleQueue.pruned([tick, other], applied: [tick.id], now: t0) == [other])
    #expect(JournalToggleQueue.pruned([tick], applied: [], now: t0.addingTimeInterval(3 * 86_400)).isEmpty)

    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try JournalToggleQueue.save([tick], JournalToggleQueue.watchPending, in: folder)
    #expect(JournalToggleQueue.load(JournalToggleQueue.watchPending, in: folder) == [tick])
    #expect(JournalToggleQueue.load("missing.json", in: folder).isEmpty)
}

@Test func tickingAnOldSnapshotRollsTheJournalOver() {
    let yesterday = WidgetSnapshot.sample(now: t0, creatineDone: true)
    let later = t0.addingTimeInterval(2 * 86_400)
    let ticked = yesterday.ticking(id: "J2", done: true, now: later)
    #expect(ticked.journal.date == JournalDay.defaultCheckIn(now: later))
    #expect(ticked.toggles(at: later).map(\.done) == [false, true, false] && ticked.journal.answered == 1)
}
