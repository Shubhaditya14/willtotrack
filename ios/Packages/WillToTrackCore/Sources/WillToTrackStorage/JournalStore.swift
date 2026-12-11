import Foundation
import GRDB
import WillToTrackModels

extension JournalItem: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "journal_item"
}

extension JournalEntry: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "journal_entry"
}

public enum JournalError: Error, Equatable, CustomStringConvertible {
    case emptyName

    public var description: String { "Give the item a name." }
}

/// Habit journal. Entries are keyed by (local date, item); my manual entry always beats a
/// Health pre-fill.
extension AppDatabase {
    // MARK: Items

    /// Adds the default items whose key isn't there yet (idempotent; archived ones stay archived).
    public func ensureDefaultJournalItems(at date: Date = Date()) async throws {
        try await writer.write { db in
            var position = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM journal_item") ?? 0
            for var item in JournalItem.defaults(at: date) {
                guard let key = item.key,
                      try JournalItem.filter(Column("key") == key).fetchCount(db) == 0 else { continue }
                item.position = position
                position += 1
                try item.insert(db)
            }
        }
    }

    public func observeJournalItems() -> some AsyncSequence<[JournalItem], any Error> {
        ValueObservation.tracking { db in try JournalItem.order(Column("position")).fetchAll(db) }
            .removeDuplicates()
            .values(in: writer)
    }

    public func journalItems() async throws -> [JournalItem] {
        try await writer.read { db in try JournalItem.order(Column("position")).fetchAll(db) }
    }

    /// Creates or updates an item (new ones go last).
    public func saveJournalItem(_ item: JournalItem, at date: Date = Date()) async throws {
        var item = item
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.name.isEmpty else { throw JournalError.emptyName }
        try await writer.write { [item] db in
            var item = item
            if try JournalItem.exists(db, key: item.id) {
                try item.update(db)
            } else {
                item.position = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM journal_item") ?? 0
                item.createdAt = item.createdAt ?? date
                try item.insert(db)
            }
        }
    }

    public func reorderJournalItems(_ ids: [String]) async throws {
        try await writer.write { db in
            for (index, id) in ids.enumerated() {
                try db.execute(sql: "UPDATE journal_item SET position = ? WHERE id = ?", arguments: [index, id])
            }
        }
    }

    /// Archived items leave the check-in but keep their history.
    public func setJournalItemArchived(id: String, archived: Bool) async throws {
        try await writer.write { db in
            try db.execute(sql: "UPDATE journal_item SET active = ? WHERE id = ?", arguments: [!archived, id])
        }
    }

    // MARK: Entries

    /// Entries for one day, keyed by item id.
    public func observeJournalEntries(date: String) -> some AsyncSequence<[String: JournalEntry], any Error> {
        ValueObservation
            .tracking { db in
                Dictionary(uniqueKeysWithValues: try JournalEntry.filter(Column("date") == date)
                    .fetchAll(db).map { ($0.itemID, $0) })
            }
            .removeDuplicates()
            .values(in: writer)
    }

    /// Saves my answer (always marked manual, so Health never overwrites it).
    public func setJournalEntry(_ entry: JournalEntry, at date: Date = Date()) async throws {
        var entry = entry
        entry.source = .manual
        entry.updatedAt = date
        try await writer.write { [entry] db in try entry.upsert(db) }
    }

    public func clearJournalEntry(date: String, itemID: String) async throws {
        _ = try await writer.write { db in
            try JournalEntry.filter(Column("date") == date && Column("item_id") == itemID).deleteAll(db)
        }
    }

    /// "Same as yesterday": copies the previous day's answers into items still empty today.
    /// Returns how many were filled.
    @discardableResult
    public func fillJournalFromPreviousDay(date: String, at now: Date = Date()) async throws -> Int {
        guard let previous = JournalDay.adding(-1, to: date) else { return 0 }
        return try await writer.write { db in
            let active = Set(try String.fetchAll(db, sql: "SELECT id FROM journal_item WHERE active = 1"))
            let filled = Set(try String.fetchAll(db, sql: "SELECT item_id FROM journal_entry WHERE date = ?",
                                                 arguments: [date]))
            var count = 0
            for var entry in try JournalEntry.filter(Column("date") == previous).fetchAll(db)
            where active.contains(entry.itemID) && !filled.contains(entry.itemID) {
                entry.date = date
                entry.source = .manual
                entry.updatedAt = now
                try entry.insert(db)
                count += 1
            }
            return count
        }
    }

    /// Writes Apple Health values for a day where I haven't entered anything myself.
    public func applyJournalHealthPrefill(_ entries: [JournalEntry], at now: Date = Date()) async throws {
        try await writer.write { db in
            for var entry in entries {
                let existing = try JournalEntry.filter(Column("date") == entry.date && Column("item_id") == entry.itemID)
                    .fetchOne(db)
                if existing?.source == .manual { continue }       // my edit wins
                entry.source = .health
                entry.updatedAt = now
                try entry.upsert(db)
            }
        }
    }

    /// Notification action "Log creatine": sets a built-in yes/no item without opening the app.
    public func logJournalYes(key: String, date: String, at now: Date = Date()) async throws {
        try await writer.write { db in
            guard let item = try JournalItem.filter(Column("key") == key).fetchOne(db) else { return }
            try JournalEntry(date: date, itemID: item.id, valueBool: true, source: .manual, updatedAt: now).upsert(db)
        }
    }

    /// Ticks made on the Watch (journal widget / Watch app), oldest first; last one per item wins.
    public func applyJournalToggles(_ toggles: [PendingJournalToggle]) async throws {
        try await writer.write { db in
            for t in toggles.sorted(by: { $0.at < $1.at }) {
                guard try JournalItem.fetchOne(db, key: t.itemID) != nil else { continue }   // item deleted since
                if t.done {
                    try JournalEntry(date: t.date, itemID: t.itemID, valueBool: true, source: .manual, updatedAt: t.at).upsert(db)
                } else {
                    try JournalEntry.filter(Column("date") == t.date && Column("item_id") == t.itemID).deleteAll(db)
                }
            }
        }
    }

    /// Every entry (for streaks, consistency and insights), oldest first.
    public func journalEntries() async throws -> [JournalEntry] {
        try await writer.read { db in try JournalEntry.order(Column("date")).fetchAll(db) }
    }
}

// MARK: - Reminder setting

extension AppDatabase {
    static let journalReminderKey = "journal_reminder_time"

    /// Evening check-in reminder time "HH:MM", or nil when off.
    public func journalReminderTime() async throws -> String? {
        try await writer.read { db in try meta(Self.journalReminderKey, db) }
    }

    public func setJournalReminderTime(_ time: String?) async throws {
        try await writer.write { db in
            if let time {
                try setMeta(Self.journalReminderKey, time, db)
            } else {
                try db.execute(sql: "DELETE FROM app_meta WHERE key = ?", arguments: [Self.journalReminderKey])
            }
        }
    }
}
