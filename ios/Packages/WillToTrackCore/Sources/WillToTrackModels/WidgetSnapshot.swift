import Foundation

/// Everything widgets and complications show — `widget_snapshot.json` in the App Group (on the
/// iPhone written by the app; on the Watch written by the Watch app from WatchConnectivity).
/// Widgets only read this file; they never query HealthKit or SQLite for display.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public static let fileName = "widget_snapshot.json"
    public static let currentVersion = 2
    /// After this long without a Health recompute, widgets say "updated N h ago".
    public static let staleAfter: TimeInterval = 3 * 3600

    public struct Dial: Codable, Equatable, Sendable {
        public var value: Double?
        /// > 0 while calibrating.
        public var calibratingRemaining: Int

        public init(value: Double?, calibratingRemaining: Int) {
            self.value = value
            self.calibratingRemaining = calibratingRemaining
        }

        enum CodingKeys: String, CodingKey {
            case value
            case calibratingRemaining = "calibrating_remaining"
        }
    }

    public struct HRVStatus: Codable, Equatable, Sendable {
        /// −1 below my normal range, 0 inside, +1 above; nil = no range yet (calibrating).
        public var flag: Int?

        public init(flag: Int?) { self.flag = flag }

        public var text: String {
            switch flag {
            case .some(let f) where f < 0: "HRV below normal"
            case .some(let f) where f > 0: "HRV above normal"
            case .some: "HRV normal"
            case .none: "HRV calibrating"
            }
        }
    }

    public struct RoutineHint: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        /// Minutes after local midnight I usually start a workout (nil = not enough history).
        public var usualStartMinute: Int?
        public var doneToday: Bool

        public init(id: String, name: String, usualStartMinute: Int?, doneToday: Bool) {
            self.id = id
            self.name = name
            self.usualStartMinute = usualStartMinute
            self.doneToday = doneToday
        }

        enum CodingKeys: String, CodingKey {
            case id, name
            case usualStartMinute = "usual_start_minute"
            case doneToday = "done_today"
        }
    }

    /// A yes/no journal item a widget button can tick.
    public struct JournalToggle: Codable, Equatable, Hashable, Identifiable, Sendable {
        /// journal_item.id
        public var id: String
        public var key: String?
        public var name: String
        public var done: Bool
        /// Shown on the Watch (journal item setting).
        public var onWatch: Bool

        public init(id: String, key: String?, name: String, done: Bool, onWatch: Bool = true) {
            self.id = id
            self.key = key
            self.name = name
            self.done = done
            self.onWatch = onWatch
        }

        enum CodingKeys: String, CodingKey {
            case id, key, name, done
            case onWatch = "on_watch"
        }

        /// Snapshots written before Phase 9 have no on_watch → true.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            key = try c.decodeIfPresent(String.self, forKey: .key)
            name = try c.decode(String.self, forKey: .name)
            done = try c.decode(Bool.self, forKey: .done)
            onWatch = try c.decodeIfPresent(Bool.self, forKey: .onWatch) ?? true
        }
    }

    public struct JournalStatus: Codable, Equatable, Sendable {
        /// The check-in day buttons write to (JournalDay.defaultCheckIn).
        public var date: String
        public var answered: Int
        public var total: Int
        /// Active yes/no items in journal order.
        public var toggles: [JournalToggle]

        public init(date: String, answered: Int, total: Int, toggles: [JournalToggle]) {
            self.date = date
            self.answered = answered
            self.total = total
            self.toggles = toggles
        }
    }

    public var version: Int
    /// The daily_metrics day shown.
    public var date: String
    /// When those metrics were last computed from Apple Health (nil = never).
    public var updatedAt: Date?
    /// When this file was written.
    public var writtenAt: Date
    public var recovery: Dial
    public var strain: Dial
    public var sleep: Dial
    public var hrv: HRVStatus
    public var status: String
    public var routine: RoutineHint?
    public var journal: JournalStatus

    public init(version: Int = currentVersion, date: String, updatedAt: Date?, writtenAt: Date, recovery: Dial,
                strain: Dial, sleep: Dial, hrv: HRVStatus, status: String, routine: RoutineHint?,
                journal: JournalStatus) {
        self.version = version
        self.date = date
        self.updatedAt = updatedAt
        self.writtenAt = writtenAt
        self.recovery = recovery
        self.strain = strain
        self.sleep = sleep
        self.hrv = hrv
        self.status = status
        self.routine = routine
        self.journal = journal
    }

    enum CodingKeys: String, CodingKey {
        case version, date, recovery, strain, sleep, hrv, status, routine, journal
        case updatedAt = "updated_at"
        case writtenAt = "written_at"
    }

    // MARK: Freshness

    /// No Health recompute for `staleAfter` (or ever).
    public func isStale(at now: Date) -> Bool {
        guard let updatedAt else { return true }
        return now.timeIntervalSince(updatedAt) > Self.staleAfter
    }

    /// The scores are for an earlier day than `now`.
    public func isPreviousDay(at now: Date, calendar: Calendar = .current) -> Bool {
        date < JournalDay.string(now, calendar: calendar)
    }

    /// Same content regardless of when it was written (to skip no-op rewrites).
    public var content: WidgetSnapshot {
        var copy = self
        copy.writtenAt = .distantPast
        return copy
    }

    // MARK: Journal buttons

    /// Toggles as they stand for the check-in day at `now` (a snapshot from an earlier check-in
    /// day shows everything unticked).
    public func toggles(at now: Date, watchOnly: Bool = false, calendar: Calendar = .current) -> [JournalToggle] {
        let current = JournalDay.defaultCheckIn(now: now, calendar: calendar) == journal.date
        return journal.toggles.filter { !watchOnly || $0.onWatch }.map { var t = $0; t.done = current && t.done; return t }
    }

    /// The two widget buttons: creatine (if it's a yes/no item) and my chosen item (default: the
    /// first other yes/no item).
    public func buttonToggles(chosenID: String?, at now: Date, watchOnly: Bool = false,
                              calendar: Calendar = .current) -> [JournalToggle] {
        let all = toggles(at: now, watchOnly: watchOnly, calendar: calendar)
        let creatine = all.first { $0.key == "creatine" }
        let chosen = all.first { $0.id == chosenID && $0.id != creatine?.id } ?? all.first { $0.id != creatine?.id }
        return [creatine, chosen].compactMap { $0 }
    }

    // MARK: Optimistic journal tick (widget button before the database confirms)

    /// Tick for the check-in day at `now`; a snapshot from an earlier check-in day is first
    /// rolled over (nothing answered yet) so the tick shows.
    public func ticking(id: String, done: Bool, now: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        var copy = self
        let day = JournalDay.defaultCheckIn(now: now, calendar: calendar)
        if copy.journal.date != day {
            copy.journal.date = day
            copy.journal.answered = 0
            for i in copy.journal.toggles.indices { copy.journal.toggles[i].done = false }
        }
        return copy.settingToggle(id: id, done: done)
    }

    public func settingToggle(id: String, done: Bool) -> WidgetSnapshot {
        var copy = self
        guard let i = copy.journal.toggles.firstIndex(where: { $0.id == id }), copy.journal.toggles[i].done != done else { return copy }
        copy.journal.toggles[i].done = done
        copy.journal.answered = min(max(copy.journal.answered + (done ? 1 : -1), 0), copy.journal.total)
        return copy
    }

    // MARK: File

    public static func url(in container: URL) -> URL { container.appending(path: fileName) }

    public static func read(from container: URL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url(in: container)) else { return nil }
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    public func write(to container: URL) throws {
        try Self.encoded(self).write(to: Self.url(in: container), options: .atomic)
    }

    public static func encoded(_ snapshot: WidgetSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(snapshot)
    }

    public static func decoded(_ data: Data) throws -> WidgetSnapshot {
        try decoder.decode(WidgetSnapshot.self, from: data)
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

// MARK: - Timeline plan

/// When a widget should redraw and how relevant it is for the Smart Stack — pure, so both widget
/// extensions share it and `swift test` covers it. Widgets aren't live: WidgetKit renders these
/// entries ahead of time and asks again after the last one.
public enum WidgetTimelinePlan {
    public struct Entry: Equatable, Sendable {
        public var date: Date
        /// 0…1 Smart Stack relevance (TimelineEntryRelevance score).
        public var relevance: Double
        public var relevanceDuration: TimeInterval
    }

    /// Smart Stack window around my usual gym start [OUR DESIGN]: 60 min before to 30 min after.
    public static let gymLead: TimeInterval = 60 * 60
    public static let gymTail: TimeInterval = 30 * 60

    /// Entries: now, when the data goes stale, local midnight (new day), and the gym window.
    public static func entries(for s: WidgetSnapshot, now: Date, calendar: Calendar = .current) -> [Entry] {
        let horizon = now.addingTimeInterval(24 * 3600)
        var window: DateInterval?
        if let r = s.routine, !r.doneToday, let minute = r.usualStartMinute {
            let midnight = calendar.startOfDay(for: now)
            for day in 0...1 {
                guard let dayStart = calendar.date(byAdding: .day, value: day, to: midnight),
                      let start = calendar.date(byAdding: .minute, value: minute, to: dayStart) else { continue }
                let w = DateInterval(start: start.addingTimeInterval(-gymLead), end: start.addingTimeInterval(gymTail))
                if w.end > now {
                    window = w
                    break
                }
            }
        }
        func relevance(at date: Date) -> (Double, TimeInterval) {
            if let window, date >= window.start, date < window.end { return (1, window.end.timeIntervalSince(date)) }   // end-exclusive
            return (0.1, 0)
        }
        var dates: Set<Date> = [now]
        if let updated = s.updatedAt, updated.addingTimeInterval(WidgetSnapshot.staleAfter) > now {
            dates.insert(updated.addingTimeInterval(WidgetSnapshot.staleAfter))
        }
        if let nextMidnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) { dates.insert(nextMidnight) }
        if let window {
            if window.start > now { dates.insert(window.start) }
            dates.insert(window.end)
        }
        return dates.filter { $0 >= now && $0 <= horizon }.sorted().map { d in
            let (score, duration) = relevance(at: d)
            return Entry(date: d, relevance: score, relevanceDuration: duration)
        }
    }
}

// MARK: - Usual start time

public enum RoutineTiming {
    /// Median minute-of-day I start workouts [OUR DESIGN]: same weekday in the last 8 weeks when
    /// there are ≥ 2, else any day in the last 8 weeks when there are ≥ 3, else nil.
    public static func usualStartMinute(starts: [Date], on day: Date, calendar: Calendar = .current) -> Int? {
        let from = day.addingTimeInterval(-56 * 86_400)
        let recent = starts.filter { $0 >= from && $0 < day }
        let weekday = calendar.component(.weekday, from: day)
        let same = recent.filter { calendar.component(.weekday, from: $0) == weekday }
        let pick = same.count >= 2 ? same : recent.count >= 3 ? recent : []
        guard !pick.isEmpty else { return nil }
        let minutes = pick.map { calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0) }.sorted()
        let mid = minutes.count / 2
        return minutes.count % 2 == 1 ? minutes[mid] : (minutes[mid - 1] + minutes[mid]) / 2
    }
}

// MARK: - Samples for previews

extension WidgetSnapshot {
    public static func sample(recovery: Double? = 72, strain: Double? = 41, sleep: Double? = 94, hrvFlag: Int? = 0,
                              updatedAgo: TimeInterval = 20 * 60, now: Date = Date(), creatineDone: Bool = false)
        -> WidgetSnapshot {
        WidgetSnapshot(
            date: JournalDay.string(now), updatedAt: now.addingTimeInterval(-updatedAgo), writtenAt: now,
            recovery: .init(value: recovery, calibratingRemaining: recovery == nil ? 6 : 0),
            strain: .init(value: strain, calibratingRemaining: strain == nil ? 9 : 0),
            sleep: .init(value: sleep, calibratingRemaining: sleep == nil ? 4 : 0),
            hrv: .init(flag: hrvFlag),
            status: recovery.map { $0 < 34 ? "HRV below your normal range — take it easier today." : "Good day to push." }
                ?? "Recovery is calibrating — keep wearing your Watch to sleep.",
            routine: .init(id: "R1", name: "Push A", usualStartMinute: 18 * 60, doneToday: false),
            journal: .init(date: JournalDay.string(now), answered: creatineDone ? 3 : 2, total: 6, toggles: [
                .init(id: "J1", key: "creatine", name: "Creatine", done: creatineDone),
                .init(id: "J2", key: "alcohol", name: "Alcohol", done: false),
                .init(id: "J3", key: nil, name: "Stretching", done: true),
            ]))
    }
}
