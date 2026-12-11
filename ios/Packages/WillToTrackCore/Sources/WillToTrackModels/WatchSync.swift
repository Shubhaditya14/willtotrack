import Foundation

extension AppGroup {
    /// This device's App Group folder (iPhone and Watch each have their own — they don't sync).
    public static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }
}

/// WatchConnectivity payload keys (iPhone ⇄ Watch). The iPhone is the source of truth: it sends
/// the widget snapshot; the Watch sends journal ticks back.
public enum WatchSync {
    /// iPhone → Watch: `WidgetSnapshot` JSON.
    public static let snapshotKey = "snapshot"
    /// iPhone → Watch: ids of Watch ticks already in the iPhone's database.
    public static let appliedKey = "applied_toggles"
    /// Watch → iPhone: `[PendingJournalToggle]` JSON.
    public static let togglesKey = "journal_toggles"
    /// iPhone → Watch: `[WatchRoutine]` JSON (routine picker, pre-filled from last time).
    public static let routinesKey = "routines"
    /// Watch → iPhone: `WatchWorkoutPayload` JSON (whole session, replaces the previous revision).
    public static let workoutKey = "workout"
    /// iPhone → Watch: `[session id: revision]` the iPhone has stored.
    public static let workoutAcksKey = "workout_acks"
}

/// A journal tick made on the Watch, waiting to reach the iPhone's database.
public struct PendingJournalToggle: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var itemID: String
    public var done: Bool
    /// Check-in day it belongs to.
    public var date: String
    public var at: Date
    /// Handed to WatchConnectivity (delivery is then guaranteed; kept until the iPhone confirms).
    public var sent: Bool

    public init(id: String = UUID().uuidString, itemID: String, done: Bool, date: String, at: Date, sent: Bool = false) {
        self.id = id
        self.itemID = itemID
        self.done = done
        self.date = date
        self.at = at
        self.sent = sent
    }
}

/// A small JSON list in an App Group (Watch: ticks to send; iPhone: ticks received while the
/// database was suspended, and ids already applied).
public enum JournalToggleQueue {
    public static let watchPending = "pending_journal.json"
    public static let phoneInbox = "watch_inbox.json"
    public static let phoneApplied = "watch_applied.json"
    static let keepFor: TimeInterval = 2 * 86_400

    public static func load(_ name: String, in container: URL) -> [PendingJournalToggle] {
        guard let data = try? Data(contentsOf: container.appending(path: name)) else { return [] }
        return (try? decoder.decode([PendingJournalToggle].self, from: data)) ?? []
    }

    public static func save(_ items: [PendingJournalToggle], _ name: String, in container: URL) throws {
        try encode(items).write(to: container.appending(path: name), options: .atomic)
    }

    public static func encode(_ items: [PendingJournalToggle]) throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return try e.encode(items)
    }

    public static func decode(_ data: Data) throws -> [PendingJournalToggle] {
        try decoder.decode([PendingJournalToggle].self, from: data)
    }

    /// Without ticks the iPhone has confirmed or older than two days.
    public static func pruned(_ items: [PendingJournalToggle], applied: Set<String>, now: Date) -> [PendingJournalToggle] {
        items.filter { !applied.contains($0.id) && now.timeIntervalSince($0.at) < keepFor }
    }

    /// The snapshot with my unconfirmed Watch ticks on top (latest per item wins), so a snapshot
    /// the iPhone built before it saw a tick doesn't untick it on the Watch.
    public static func applying(_ items: [PendingJournalToggle], to snapshot: WidgetSnapshot) -> WidgetSnapshot {
        items.filter { $0.date == snapshot.journal.date }.sorted { $0.at < $1.at }
            .reduce(snapshot) { $0.settingToggle(id: $1.itemID, done: $1.done) }
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
