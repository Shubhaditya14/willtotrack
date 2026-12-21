import Foundation

/// One health reading as plain values, so nothing outside the iOS app target imports HealthKit.
public struct HealthSample: Equatable, Sendable {
    /// When the reading applies (HealthKit's end date).
    public var date: Date
    public var value: Double
    public var unit: String
    /// Device or app that recorded it, e.g. "Apple Watch".
    public var source: String

    public init(date: Date, value: Double, unit: String, source: String) {
        self.date = date
        self.value = value
        self.unit = unit
        self.source = source
    }
}

public enum SleepStage: String, CaseIterable, Hashable, Sendable {
    case core, deep, rem, unspecified, awake

    public var isAsleep: Bool { self != .awake }

    public var displayName: String {
        switch self {
        case .core: "Core"
        case .deep: "Deep"
        case .rem: "REM"
        case .unspecified: "Asleep"
        case .awake: "Awake"
        }
    }
}

/// One Apple Watch sleep-stage segment.
public struct SleepSegment: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var stage: SleepStage
    public var source: String

    public init(start: Date, end: Date, stage: SleepStage, source: String) {
        self.start = start
        self.end = end
        self.stage = stage
        self.source = source
    }
}

/// A sleep session: consecutive segments with no gap longer than `sessionGap`.
public struct SleepNight: Equatable, Sendable {
    public var start: Date
    public var end: Date
    /// Seconds per stage.
    public var stages: [SleepStage: TimeInterval]
    public var source: String

    public init(start: Date, end: Date, stages: [SleepStage: TimeInterval], source: String) {
        self.start = start
        self.end = end
        self.stages = stages
        self.source = source
    }

    /// Total time asleep (all stages except awake), in seconds.
    public var asleep: TimeInterval {
        stages.filter { $0.key.isAsleep }.values.reduce(0, +)
    }

    /// Same session split as research/health_data.py (SLEEP_SESSION_GAP = 3 h).
    public static let sessionGap: TimeInterval = 3 * 3600

    /// "Last night" for the Today screen: the session that ended most recently before noon today
    /// (local time). Display rule only; the metric day boundary is still OPEN in ALGORITHMS.md.
    public static func lastNight(from segments: [SleepSegment], now: Date,
                                 calendar: Calendar = .current) -> SleepNight? {
        guard let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) else {
            return nil
        }
        return sessions(from: segments)
            .filter { $0.end <= noon && $0.asleep > 0 }
            .max { $0.end < $1.end }
    }

    public static func sessions(from segments: [SleepSegment]) -> [SleepNight] {
        var nights: [SleepNight] = []
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let seconds = segment.end.timeIntervalSince(segment.start)
            if var last = nights.last, segment.start.timeIntervalSince(last.end) <= sessionGap {
                last.end = max(last.end, segment.end)
                last.stages[segment.stage, default: 0] += seconds
                nights[nights.count - 1] = last
            } else {
                nights.append(SleepNight(start: segment.start, end: segment.end,
                                         stages: [segment.stage: seconds], source: segment.source))
            }
        }
        return nights
    }
}

/// One day's Apple Health totals used to pre-fill journal items.
public struct HealthDayTotals: Equatable, Sendable {
    public var lastCaffeine: Date?
    public var alcoholDrinks: Double?
    public var waterML: Double?
    public var mindfulMinutes: Double?

    public init(lastCaffeine: Date? = nil, alcoholDrinks: Double? = nil, waterML: Double? = nil,
                mindfulMinutes: Double? = nil) {
        self.lastCaffeine = lastCaffeine
        self.alcoholDrinks = alcoholDrinks
        self.waterML = waterML
        self.mindfulMinutes = mindfulMinutes
    }
}

/// Journal insight outcomes measured on a morning (`day` = local wake date).
public struct DailyOutcome: Equatable, Sendable {
    public var day: String
    /// Mean HRV SDNN during the night that ended this morning.
    public var hrvMs: Double?
    /// Mean of ln(SDNN) over those readings (what the §3 baseline uses).
    public var hrvLnMean: Double?
    public var rhrBpm: Double?
    public var sleepMinutes: Double?
    public var deepSleepMinutes: Double?

    public init(day: String, hrvMs: Double? = nil, hrvLnMean: Double? = nil, rhrBpm: Double? = nil,
                sleepMinutes: Double? = nil, deepSleepMinutes: Double? = nil) {
        self.day = day
        self.hrvMs = hrvMs
        self.hrvLnMean = hrvLnMean ?? hrvMs.map { log($0) }
        self.rhrBpm = rhrBpm
        self.sleepMinutes = sleepMinutes
        self.deepSleepMinutes = deepSleepMinutes
    }
}

/// An Apple Health workout (e.g. Traditional Strength Training recorded by the Watch).
public struct HealthWorkoutSummary: Equatable, Sendable {
    public var uuid: String
    public var start: Date
    public var end: Date
    public var activity: String
    public var isStrength: Bool
    public var source: String
    /// HKMetadataKeyExternalUUID — our session id on workouts the WillToTrack Watch app saved.
    public var externalID: String?

    public init(uuid: String, start: Date, end: Date, activity: String, isStrength: Bool, source: String,
                externalID: String? = nil) {
        self.uuid = uuid
        self.externalID = externalID
        self.start = start
        self.end = end
        self.activity = activity
        self.isStrength = isStrength
        self.source = source
    }

    /// Seconds this workout overlaps an interval.
    public func overlap(with interval: DateInterval) -> TimeInterval {
        max(0, min(end, interval.end).timeIntervalSince(max(start, interval.start)))
    }
}

/// Everything the cardio analysis needs about one Apple Health workout (ALGORITHMS.md §11).
public struct HealthWorkoutDetail: Sendable {
    public struct DistanceSample: Equatable, Sendable {
        public var start: Date
        public var end: Date
        public var meters: Double
        public init(start: Date, end: Date, meters: Double) {
            self.start = start
            self.end = end
            self.meters = meters
        }
    }

    public var summary: HealthWorkoutSummary
    /// Paused periods (pause/resume and auto-pause events).
    public var pauses: [DateInterval]
    /// The workout's own distance samples (empty for activities without distance).
    public var distance: [DistanceSample]
    public var totalDistanceM: Double?
    /// The WorkoutKit plan it ran, with targets as bpm/pace; its id and name.
    public var plan: CardioPlan?
    public var planID: String?
    public var planName: String?
    /// Apple's Cardio Recovery (heartRateRecoveryOneMinute) recorded after the workout.
    public var appleHRR60: Double?

    public init(summary: HealthWorkoutSummary, pauses: [DateInterval] = [], distance: [DistanceSample] = [],
                totalDistanceM: Double? = nil, plan: CardioPlan? = nil, planID: String? = nil, planName: String? = nil,
                appleHRR60: Double? = nil) {
        self.summary = summary
        self.pauses = pauses
        self.distance = distance
        self.totalDistanceM = totalDistanceM
        self.plan = plan
        self.planID = planID
        self.planName = planName
        self.appleHRR60 = appleHRR60
    }
}

public struct HeartRatePoint: Equatable, Sendable {
    public var date: Date
    public var bpm: Double

    public init(date: Date, bpm: Double) {
        self.date = date
        self.bpm = bpm
    }
}

/// Characteristics from Apple Health (nil when not set or not shared).
public struct HealthProfile: Equatable, Sendable {
    public var sex: String?
    public var dateOfBirth: DateComponents?

    public init(sex: String? = nil, dateOfBirth: DateComponents? = nil) {
        self.sex = sex
        self.dateOfBirth = dateOfBirth
    }
}

/// Whether the HealthKit permission sheet still needs to be shown.
public enum HealthAuthorizationRequest: Sendable {
    /// Never asked (or new types were added): show the sheet.
    case shouldRequest
    /// Already asked. HealthKit does not reveal which read types were allowed.
    case alreadyRequested
    case unknown
}

/// Read access to the health values the app needs. HealthKitDataSource (iOS app target)
/// implements it on device; FakeHealthDataSource serves previews and tests.
public protocol HealthDataSource: Sendable {
    var isAvailable: Bool { get }
    func authorizationRequest() async throws -> HealthAuthorizationRequest
    /// Shows the system sheet for every read type at once. No write types.
    func requestReadAuthorization() async throws
    func latestRestingHeartRate() async throws -> HealthSample?
    func latestHeartRateVariability() async throws -> HealthSample?
    func latestVO2Max() async throws -> HealthSample?
    func lastNightSleep(now: Date) async throws -> SleepNight?
    /// Totals for one local day (journal pre-fill).
    func dayTotals(day: String) async throws -> HealthDayTotals
    /// Morning outcomes for every day in [start, end] (journal insights).
    func dailyOutcomes(from start: Date, to end: Date) async throws -> [DailyOutcome]
    /// Apple Health workouts overlapping an interval (set cost: match my session).
    func workouts(overlapping interval: DateInterval) async throws -> [HealthWorkoutSummary]
    /// Heart-rate samples in [start, end], oldest first.
    func heartRate(from start: Date, to end: Date) async throws -> [HeartRatePoint]
    /// Median of Apple's daily resting HR over the `days` before `date` (HRrest, shared inputs).
    func restingHeartRateMedian(days: Int, endingAt date: Date) async throws -> Double?
    /// Spike-filtered highest HR across workouts in the `days` before `date` (shared inputs).
    func observedHRMax(days: Int, endingAt date: Date) async throws -> Double?
    func profile() async -> HealthProfile
    /// VO2 max estimates since `start` (Today trend card).
    func vo2MaxSamples(from start: Date) async throws -> [HealthSample]
    /// Pauses, distance samples, plan and Cardio Recovery of one workout (cardio analysis).
    func workoutDetail(uuid: String) async throws -> HealthWorkoutDetail?
    /// Latest body mass in kg (bodyweight trophies).
    func latestBodyMassKg() async throws -> Double?
}

/// Realistic sample values for SwiftUI previews and tests.
public struct FakeHealthDataSource: HealthDataSource {
    public var isAvailable: Bool
    public var request: HealthAuthorizationRequest
    public var hasData: Bool

    public init(isAvailable: Bool = true, request: HealthAuthorizationRequest = .alreadyRequested,
                hasData: Bool = true) {
        self.isAvailable = isAvailable
        self.request = request
        self.hasData = hasData
    }

    public func authorizationRequest() async throws -> HealthAuthorizationRequest { request }
    public func requestReadAuthorization() async throws {}

    public func latestRestingHeartRate() async throws -> HealthSample? {
        sample(52, "bpm", hoursAgo: 3)
    }

    public func latestHeartRateVariability() async throws -> HealthSample? {
        sample(64, "ms", hoursAgo: 5)
    }

    public func latestVO2Max() async throws -> HealthSample? {
        sample(47.8, "mL/kg/min", hoursAgo: 52)
    }

    public func lastNightSleep(now: Date) async throws -> SleepNight? {
        guard hasData else { return nil }
        let end = Calendar.current.date(bySettingHour: 6, minute: 55, second: 0, of: now) ?? now
        let hour: TimeInterval = 3600
        return SleepNight(start: end.addingTimeInterval(-7.6 * hour), end: end,
                          stages: [.core: 3.9 * hour, .deep: 1.1 * hour, .rem: 1.75 * hour,
                                   .awake: 0.5 * hour],
                          source: "Apple Watch")
    }

    public func dayTotals(day: String) async throws -> HealthDayTotals {
        guard hasData, let start = JournalDay.interval(day)?.start else { return HealthDayTotals() }
        return HealthDayTotals(lastCaffeine: start.addingTimeInterval(15.5 * 3600), alcoholDrinks: 1,
                               waterML: 1800, mindfulMinutes: 10)
    }

    /// 120 synthetic mornings: lower HRV and higher RHR on every third day.
    public func dailyOutcomes(from start: Date, to end: Date) async throws -> [DailyOutcome] {
        guard hasData, let first = JournalDay.number(JournalDay.string(start)),
              let last = JournalDay.number(JournalDay.string(end)) else { return [] }
        return (first...last).map { n in
            let rough = n % 3 == 0
            return DailyOutcome(day: JournalDay.string(number: n), hrvMs: rough ? 52 : 66,
                                rhrBpm: rough ? 56 : 51, sleepMinutes: rough ? 380 : 450,
                                deepSleepMinutes: rough ? 50 : 70)
        }
    }

    public func workouts(overlapping interval: DateInterval) async throws -> [HealthWorkoutSummary] {
        guard hasData else { return [] }
        return [HealthWorkoutSummary(uuid: "FAKE-WORKOUT", start: interval.start.addingTimeInterval(120),
                                     end: interval.end.addingTimeInterval(-120), activity: "traditional_strength_training",
                                     isStrength: true, source: "Apple Watch")]
    }

    /// 5 s samples: ~95 bpm resting, a 40 s effort every 3 minutes.
    public func heartRate(from start: Date, to end: Date) async throws -> [HeartRatePoint] {
        guard hasData else { return [] }
        return stride(from: 0.0, through: end.timeIntervalSince(start), by: 5).map { t in
            let phase = t.truncatingRemainder(dividingBy: 180)
            let effort = phase < 40 ? 40 * phase / 40 : 40 * exp(-(phase - 40) / 40)
            return HeartRatePoint(date: start.addingTimeInterval(t), bpm: 95 + effort)
        }
    }

    public func restingHeartRateMedian(days: Int, endingAt date: Date) async throws -> Double? {
        hasData ? 52 : nil
    }

    public func observedHRMax(days: Int, endingAt date: Date) async throws -> Double? {
        hasData ? 191 : nil
    }

    /// A 4×4 run: 10 min warm-up, 4 × (4 + 3 min), 5 min cool-down at 3 m/s, one 1-min pause.
    public func workoutDetail(uuid: String) async throws -> HealthWorkoutDetail? {
        guard hasData else { return nil }
        let start = Date().addingTimeInterval(-3 * 3600), end = start.addingTimeInterval(44 * 60)
        let pause = DateInterval(start: start.addingTimeInterval(1200), duration: 60)
        let distance = stride(from: 0.0, to: 44 * 60, by: 10).compactMap { t -> HealthWorkoutDetail.DistanceSample? in
            pause.contains(start.addingTimeInterval(t)) ? nil
                : .init(start: start.addingTimeInterval(t), end: start.addingTimeInterval(t + 10), meters: 30)
        }
        let plan = CardioPlan(activity: .running, location: .outdoor,
                              warmup: .init(kind: .warmup, goal: .time(seconds: 600)),
                              blocks: [.init(iterations: 4, steps: [
                                  .init(kind: .work, goal: .time(seconds: 240), target: .heartRate(low: 171, high: 181)),
                                  .init(kind: .recovery, goal: .time(seconds: 180)),
                              ])], cooldown: .init(kind: .cooldown, goal: .open))
        return HealthWorkoutDetail(
            summary: HealthWorkoutSummary(uuid: uuid, start: start, end: end, activity: "running", isStrength: false,
                                          source: "Apple Watch"),
            pauses: [pause], distance: distance, totalDistanceM: distance.reduce(0) { $0 + $1.meters },
            plan: plan, planID: nil, planName: "Norwegian 4×4", appleHRR60: 31)
    }

    public func latestBodyMassKg() async throws -> Double? { hasData ? 78 : nil }

    public func vo2MaxSamples(from start: Date) async throws -> [HealthSample] {
        guard hasData else { return [] }
        return (0..<12).map { i in
            HealthSample(date: Date().addingTimeInterval(-Double(11 - i) * 14 * 86_400),
                         value: 45.5 + 0.2 * Double(i), unit: "mL/kg/min", source: "Apple Watch")
        }
    }

    public func profile() async -> HealthProfile {
        HealthProfile(sex: "male", dateOfBirth: DateComponents(year: 1990, month: 6, day: 15))
    }

    private func sample(_ value: Double, _ unit: String, hoursAgo: Double) -> HealthSample? {
        hasData ? HealthSample(date: Date().addingTimeInterval(-hoursAgo * 3600), value: value,
                               unit: unit, source: "Apple Watch") : nil
    }
}
