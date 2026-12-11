import Foundation
import GRDB
import WillToTrackModels

/// Builds `widget_snapshot.json` from the database (the app on every relevant change, the iOS
/// widget extension after a journal button) and reads/writes it in the App Group.
extension AppDatabase {
    public func widgetSnapshot(now: Date = Date(), calendar: Calendar = .current) async throws -> WidgetSnapshot {
        try await writer.read { db in try Self.buildWidgetSnapshot(db, now: now, calendar: calendar) }
    }

    /// Emits a new snapshot whenever daily_metrics, the journal, routines or workouts change.
    public func observeWidgetSnapshot(calendar: Calendar = .current) -> some AsyncSequence<WidgetSnapshot, any Error> {
        ValueObservation.tracking { db in try Self.buildWidgetSnapshot(db, now: Date(), calendar: calendar).content }
            .removeDuplicates()
            .values(in: writer)
    }

    static func buildWidgetSnapshot(_ db: Database, now: Date, calendar: Calendar) throws -> WidgetSnapshot {
        let today = JournalDay.string(now, calendar: calendar)
        let day = try DailyMetrics.filter(Column("date") <= today).order(Column("date").desc).fetchOne(db)

        // Journal: the day the buttons write to (same rule as the reminder's "Log creatine").
        let checkIn = JournalDay.defaultCheckIn(now: now, calendar: calendar)
        let items = try JournalItem.filter(Column("active") == true).order(Column("position")).fetchAll(db)
        let entries = try JournalEntry.filter(Column("date") == checkIn).fetchAll(db)
        let answered = Set(entries.map(\.itemID)), done = Set(entries.filter { $0.valueBool == true }.map(\.itemID))
        let toggles = items.filter { $0.kind == .bool }
            .map { WidgetSnapshot.JournalToggle(id: $0.id, key: $0.key, name: $0.name, done: done.contains($0.id), onWatch: $0.onWatch) }
            .sorted { ($0.key == "creatine" ? 0 : 1) < ($1.key == "creatine" ? 0 : 1) }   // creatine first, else journal order
        let journal = WidgetSnapshot.JournalStatus(date: checkIn, answered: items.filter { answered.contains($0.id) }.count,
                                                   total: items.count, toggles: toggles)

        return WidgetSnapshot(
            date: day?.date ?? today, updatedAt: day?.computedAt, writtenAt: now,
            recovery: .init(value: day?.recovery, calibratingRemaining: day?.recoveryCalibrating ?? 14),
            strain: .init(value: day?.strainScore, calibratingRemaining: day?.strainCalibrating ?? 14),
            sleep: .init(value: day?.sleepScore, calibratingRemaining: day?.sleepCalibrating ?? 14),
            hrv: .init(flag: day?.hrvLower == nil ? nil : day?.hrvFlag),
            status: day.map(TodayStatus.line) ?? "Open WillToTrack to compute today's scores.",
            routine: try routineHint(db, now: now, calendar: calendar), journal: journal)
    }

    /// Today's routine [OUR DESIGN]: the one I already did today, else the next one in My Routines
    /// order after the last routine I did (wrapping), else the first.
    static func routineHint(_ db: Database, now: Date, calendar: Calendar) throws -> WidgetSnapshot.RoutineHint? {
        let routines = try Routine.order(Column("position")).fetchAll(db)
        guard !routines.isEmpty else { return nil }
        let starts = try Date.fetchAll(db, sql: """
            SELECT started_at FROM workout_session
            WHERE ended_at IS NOT NULL AND started_at >= ? AND started_at <= ?
            """, arguments: [now.addingTimeInterval(-56 * 86_400), now])
        let usual = RoutineTiming.usualStartMinute(starts: starts, on: now, calendar: calendar)
        let last = try WorkoutSession.filter(Column("ended_at") != nil && Column("routine_id") != nil && Column("started_at") <= now)
            .order(Column("started_at").desc).fetchOne(db)
        if let last, calendar.isDate(last.startedAt, inSameDayAs: now),
           let routine = routines.first(where: { $0.id == last.routineID }) {
            return .init(id: routine.id, name: routine.name, usualStartMinute: usual, doneToday: true)
        }
        let next = last.flatMap { l in routines.firstIndex { $0.id == l.routineID } }.map { routines[($0 + 1) % routines.count] }
            ?? routines[0]
        return .init(id: next.id, name: next.name, usualStartMinute: usual, doneToday: false)
    }

    // MARK: File in the App Group

    public static func writeWidgetSnapshot(_ snapshot: WidgetSnapshot, inGroupContainer container: URL? = appGroupContainer) throws {
        guard let container else { throw AppDatabaseError.appGroupUnavailable(AppGroup.identifier) }
        try snapshot.write(to: container)
    }

    public static func readWidgetSnapshot(inGroupContainer container: URL? = appGroupContainer) -> WidgetSnapshot? {
        container.flatMap(WidgetSnapshot.read(from:))
    }
}
