import Foundation

public enum JournalKind: String, Codable, CaseIterable, Hashable, Sendable {
    case bool, time, amount, rating, note

    public var displayName: String {
        switch self {
        case .bool: "Yes / no"
        case .time: "Time of day"
        case .amount: "Amount"
        case .rating: "Rating 1–5"
        case .note: "Note"
        }
    }
}

/// Apple Health value that can pre-fill an item (my own entry always wins).
public enum JournalHealthSource: String, Codable, CaseIterable, Hashable, Sendable {
    case caffeineTime = "caffeine_time"
    case alcoholDrinks = "alcohol_drinks"
    case waterML = "water_ml"
    case mindfulMinutes = "mindful_minutes"

    public var displayName: String {
        switch self {
        case .caffeineTime: "Time of last caffeine"
        case .alcoholDrinks: "Alcoholic drinks"
        case .waterML: "Water (mL)"
        case .mindfulMinutes: "Mindful minutes"
        }
    }

    public var kind: JournalKind { self == .caffeineTime ? .time : .amount }
}

public struct JournalItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    /// Stable name for built-in items ("creatine"); nil for mine.
    public var key: String?
    public var name: String
    public var kind: JournalKind
    public var unit: String?
    /// false = archived (hidden from the check-in; history kept).
    public var active: Bool
    public var position: Int
    /// Insights yes/no split: time → minutes after midnight (yes if at/after); amount → yes if
    /// more than this; rating → yes if at least this. Defaults: 0 drinks, rating 4.
    public var insightThreshold: Double?
    public var insightsEnabled: Bool
    /// Yes/no items: offered on the Watch (app and complication).
    public var onWatch: Bool
    public var healthSource: JournalHealthSource?
    public var createdAt: Date?

    public init(id: String = UUID().uuidString, key: String? = nil, name: String, kind: JournalKind,
                unit: String? = nil, active: Bool = true, position: Int = 0,
                insightThreshold: Double? = nil, insightsEnabled: Bool = true,
                healthSource: JournalHealthSource? = nil, createdAt: Date? = nil, onWatch: Bool = true) {
        self.id = id
        self.onWatch = onWatch
        self.key = key
        self.name = name
        self.kind = kind
        self.unit = unit
        self.active = active
        self.position = position
        self.insightThreshold = insightThreshold
        self.insightsEnabled = insightsEnabled
        self.healthSource = healthSource
        self.createdAt = createdAt
    }

    public enum CodingKeys: String, CodingKey {
        case id, key, name, kind, unit, active, position
        case insightThreshold = "insight_threshold"
        case insightsEnabled = "insights_enabled"
        case onWatch = "on_watch"
        case healthSource = "health_source"
        case createdAt = "created_at"
    }

    /// Which insights group a day's entry falls in; nil = not comparable (no value, or a note).
    /// Times before 05:00 count as after midnight of the same evening (00:30 is "later" than 22:00).
    public func isYes(_ entry: JournalEntry) -> Bool? {
        switch kind {
        case .bool:
            return entry.valueBool
        case .time:
            guard let minutes = entry.valueTime.flatMap(JournalDay.minutes) else { return nil }
            let adjusted = minutes < 5 * 60 ? minutes + 24 * 60 : minutes
            return Double(adjusted) >= (insightThreshold ?? 22 * 60)
        case .amount:
            return entry.valueNum.map { $0 > (insightThreshold ?? 0) }
        case .rating:
            return entry.valueNum.map { $0 >= (insightThreshold ?? 4) }
        case .note:
            return nil
        }
    }

    /// The default check-in items (PRODUCT.md §6).
    public static func defaults(at date: Date) -> [JournalItem] {
        let items: [(String, String, JournalKind, String?, Double?, Bool, JournalHealthSource?)] = [
            ("creatine", "Creatine", .bool, nil, nil, false, nil),
            ("last_meal", "Last meal time", .time, nil, 22 * 60, true, nil),
            ("last_caffeine", "Last caffeine time", .time, nil, 14 * 60, true, .caffeineTime),
            ("alcohol", "Alcohol", .amount, "drinks", 0, true, .alcoholDrinks),
            ("screens_in_bed", "Screens in bed", .bool, nil, nil, true, nil),
            ("stretching", "Stretching", .bool, nil, nil, true, nil),
            ("morning_sunlight", "Morning sunlight", .bool, nil, nil, true, nil),
            ("stress", "Stress", .rating, nil, 4, true, nil),
            ("soreness", "Soreness", .rating, nil, 4, true, nil),
        ]
        return items.enumerated().map { index, item in
            JournalItem(key: item.0, name: item.1, kind: item.2, unit: item.3, position: index,
                        insightThreshold: item.4, insightsEnabled: item.5, healthSource: item.6,
                        createdAt: date)
        }
    }
}

public struct JournalEntry: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable { case manual, health }

    /// Local calendar date "YYYY-MM-DD".
    public var date: String
    public var itemID: String
    public var valueBool: Bool?
    /// "HH:MM".
    public var valueTime: String?
    public var valueNum: Double?
    public var valueText: String?
    public var source: Source
    public var updatedAt: Date?

    public init(date: String, itemID: String, valueBool: Bool? = nil, valueTime: String? = nil,
                valueNum: Double? = nil, valueText: String? = nil, source: Source = .manual,
                updatedAt: Date? = nil) {
        self.date = date
        self.itemID = itemID
        self.valueBool = valueBool
        self.valueTime = valueTime
        self.valueNum = valueNum
        self.valueText = valueText
        self.source = source
        self.updatedAt = updatedAt
    }

    public enum CodingKeys: String, CodingKey {
        case date, source
        case itemID = "item_id"
        case valueBool = "value_bool"
        case valueTime = "value_time"
        case valueNum = "value_num"
        case valueText = "value_text"
        case updatedAt = "updated_at"
    }

    /// True for a logged "yes"/value (streaks and consistency count these days).
    public var counts: Bool {
        if let valueBool { return valueBool }
        if let valueText { return !valueText.isEmpty }
        return valueTime != nil || valueNum != nil
    }
}

/// Local calendar days as "YYYY-MM-DD" strings and day numbers (days since 1970-01-01).
public enum JournalDay {
    public static func string(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func number(_ day: String) -> Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        guard let date = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else {
            return nil
        }
        return Int((date.timeIntervalSince1970 / 86_400).rounded())
    }

    public static func string(number: Int) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        return string(Date(timeIntervalSince1970: Double(number) * 86_400), calendar: utc)
    }

    public static func adding(_ days: Int, to day: String) -> String? {
        number(day).map { string(number: $0 + days) }
    }

    /// The check-in defaults to yesterday before 14:00 (logging last night), today after.
    public static func defaultCheckIn(now: Date = Date(), calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: now)
        let day = hour < 14 ? calendar.date(byAdding: .day, value: -1, to: now) ?? now : now
        return string(day, calendar: calendar)
    }

    /// Local midnight-to-midnight interval of a "YYYY-MM-DD" day.
    public static func interval(_ day: String, calendar: Calendar = .current) -> DateInterval? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// "22:30" → 1350.
    public static func minutes(_ time: String) -> Int? {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }

    public static func time(minutes: Int) -> String {
        String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
    }
}
