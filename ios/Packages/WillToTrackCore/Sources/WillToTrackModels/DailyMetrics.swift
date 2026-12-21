import Foundation

/// One day of computed metrics (daily_metrics row). Inputs are raw Health values; the rest is
/// derived by WillToTrackAlgorithms.DailySeries. nil = no data or still calibrating.
public struct DailyMetrics: Codable, Hashable, Identifiable, Sendable {
    /// Local calendar date "YYYY-MM-DD".
    public var date: String
    // Inputs
    public var rhr: Double?
    public var hrvLn: Double?
    public var sleepMinutes: Double?
    /// Daily load in TRIMP AU (HR-TRIMP + calibrated sRPE fallback).
    public var strain: Double
    public var srpeLoad: Double?
    // Derived
    public var rhrBaseline: Double?
    public var rhrBaselineSD: Double?
    public var hrvRolling: Double?
    public var hrvBaseline: Double?
    public var hrvBaselineSD: Double?
    public var hrvLower: Double?
    public var hrvUpper: Double?
    public var hrvFlag: Int
    public var sleepBaseline: Double?
    public var sleepBaselineSD: Double?
    public var fitness: Double
    public var fatigue: Double
    public var form: Double
    public var recovery: Double?
    /// JSON: signed z components {"hrv":…, "rhr":…, "sleep":…}.
    public var recoveryComponents: String?
    public var recoveryCalibrating: Int
    public var strainScore: Double?
    public var strainReference: Double?
    public var strainCalibrating: Int
    public var sleepNeed: Double?
    public var sleepScore: Double?
    public var sleepCalibrating: Int
    public var computedAt: Date
    public var algoVersion: Int

    public var id: String { date }

    public init(date: String, rhr: Double? = nil, hrvLn: Double? = nil, sleepMinutes: Double? = nil,
                strain: Double = 0, srpeLoad: Double? = nil, rhrBaseline: Double? = nil,
                rhrBaselineSD: Double? = nil, hrvRolling: Double? = nil, hrvBaseline: Double? = nil,
                hrvBaselineSD: Double? = nil, hrvLower: Double? = nil, hrvUpper: Double? = nil,
                hrvFlag: Int = 0, sleepBaseline: Double? = nil, sleepBaselineSD: Double? = nil,
                fitness: Double = 0, fatigue: Double = 0, form: Double = 0, recovery: Double? = nil,
                recoveryComponents: String? = nil, recoveryCalibrating: Int = 0, strainScore: Double? = nil,
                strainReference: Double? = nil, strainCalibrating: Int = 0, sleepNeed: Double? = nil,
                sleepScore: Double? = nil, sleepCalibrating: Int = 0, computedAt: Date = Date(),
                algoVersion: Int = 1) {
        self.date = date
        self.rhr = rhr
        self.hrvLn = hrvLn
        self.sleepMinutes = sleepMinutes
        self.strain = strain
        self.srpeLoad = srpeLoad
        self.rhrBaseline = rhrBaseline
        self.rhrBaselineSD = rhrBaselineSD
        self.hrvRolling = hrvRolling
        self.hrvBaseline = hrvBaseline
        self.hrvBaselineSD = hrvBaselineSD
        self.hrvLower = hrvLower
        self.hrvUpper = hrvUpper
        self.hrvFlag = hrvFlag
        self.sleepBaseline = sleepBaseline
        self.sleepBaselineSD = sleepBaselineSD
        self.fitness = fitness
        self.fatigue = fatigue
        self.form = form
        self.recovery = recovery
        self.recoveryComponents = recoveryComponents
        self.recoveryCalibrating = recoveryCalibrating
        self.strainScore = strainScore
        self.strainReference = strainReference
        self.strainCalibrating = strainCalibrating
        self.sleepNeed = sleepNeed
        self.sleepScore = sleepScore
        self.sleepCalibrating = sleepCalibrating
        self.computedAt = computedAt
        self.algoVersion = algoVersion
    }

    public enum CodingKeys: String, CodingKey {
        case date, rhr, strain, fitness, fatigue, form, recovery
        case hrvLn = "hrv_ln"
        case sleepMinutes = "sleep_minutes"
        case srpeLoad = "srpe_load"
        case rhrBaseline = "rhr_baseline"
        case rhrBaselineSD = "rhr_baseline_sd"
        case hrvRolling = "hrv_rolling"
        case hrvBaseline = "hrv_baseline"
        case hrvBaselineSD = "hrv_baseline_sd"
        case hrvLower = "hrv_lower"
        case hrvUpper = "hrv_upper"
        case hrvFlag = "hrv_flag"
        case sleepBaseline = "sleep_baseline"
        case sleepBaselineSD = "sleep_baseline_sd"
        case recoveryComponents = "recovery_components"
        case recoveryCalibrating = "recovery_calibrating"
        case strainScore = "strain_score"
        case strainReference = "strain_reference"
        case strainCalibrating = "strain_calibrating"
        case sleepNeed = "sleep_need"
        case sleepScore = "sleep_score"
        case sleepCalibrating = "sleep_calibrating"
        case computedAt = "computed_at"
        case algoVersion = "algo_version"
    }
}

/// One workout's contribution to a day's strain (workout_load row).
public struct WorkoutLoad: Codable, Hashable, Identifiable, Sendable {
    public enum Source: String, Codable, Sendable {
        /// Banister TRIMP from Watch heart rate.
        case hr
        /// Strength session without usable HR: k · sRPE (§1b).
        case srpe
        /// Neither usable HR nor a calibrated sRPE factor yet: counted as 0.
        case none
        /// ≥ 50 % inside another workout already counted (two apps, one session): 0 (§11).
        case overlap
    }

    /// HealthKit workout UUID, or "session:<id>" for an app workout without one.
    public var id: String
    public var date: String
    public var start: Date
    public var end: Date
    public var activity: String
    public var source: Source
    public var load: Double
    public var hrCoverage: Double?
    public var sessionID: String?
    public var computedAt: Date
    public var algoVersion: Int

    public init(id: String, date: String, start: Date, end: Date, activity: String, source: Source,
                load: Double, hrCoverage: Double?, sessionID: String?, computedAt: Date = Date(),
                algoVersion: Int = 1) {
        self.id = id
        self.date = date
        self.start = start
        self.end = end
        self.activity = activity
        self.source = source
        self.load = load
        self.hrCoverage = hrCoverage
        self.sessionID = sessionID
        self.computedAt = computedAt
        self.algoVersion = algoVersion
    }

    public enum CodingKeys: String, CodingKey {
        case id, date, start, end, activity, source, load
        case hrCoverage = "hr_coverage"
        case sessionID = "session_id"
        case computedAt = "computed_at"
        case algoVersion = "algo_version"
    }
}

/// The one-line Today status (ALGORITHMS.md §4b display rules) — plain rules, no AI.
public enum TodayStatus {
    /// The same rules as `line`, split for display: the advice as a headline, the facts below it.
    public static func parts(_ day: DailyMetrics) -> (headline: String, detail: String?) {
        let facts = factList(day)
        func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() + "." }
        guard let recovery = day.recovery else {
            return ("Recovery is calibrating", facts.isEmpty ? "Keep wearing your Watch to sleep." : sentence(facts.joined(separator: ", ")))
        }
        let advice = recovery < 34 ? "take it easier today"
            : recovery < 67 ? "train as planned, keep intensity in check" : "good day to push"
        return (sentence(advice), facts.isEmpty ? nil : sentence(facts.joined(separator: ", ")))
    }

    static func factList(_ day: DailyMetrics) -> [String] {
        var parts: [String] = []
        if day.hrvFlag < 0 { parts.append("HRV below your normal range") }
        if day.hrvFlag > 0 { parts.append("HRV above your normal range") }
        if let rhr = day.rhr, let base = day.rhrBaseline, abs(rhr - base) >= 3 {
            let delta = Int((rhr - base).rounded())
            parts.append("RHR \(delta > 0 ? "+" : "−")\(abs(delta)) bpm")
        }
        if let sleep = day.sleepScore, sleep < 85 { parts.append("short on sleep") }
        return parts
    }

    public static func line(_ day: DailyMetrics) -> String {
        var parts: [String] = []
        if day.hrvFlag < 0 { parts.append("HRV below your normal range") }
        if day.hrvFlag > 0 { parts.append("HRV above your normal range") }
        if let rhr = day.rhr, let base = day.rhrBaseline, abs(rhr - base) >= 3 {
            let delta = Int((rhr - base).rounded())
            parts.append("RHR \(delta > 0 ? "+" : "−")\(abs(delta)) bpm")
        }
        if let sleep = day.sleepScore, sleep < 85 { parts.append("short on sleep") }
        let facts = parts.joined(separator: ", ")
        guard let recovery = day.recovery else {
            return facts.isEmpty ? "Recovery is calibrating — keep wearing your Watch to sleep." : facts + "."
        }
        let advice = recovery < 34 ? "take it easier today"
            : recovery < 67 ? "train as planned, keep intensity in check" : "good day to push"
        if facts.isEmpty { return advice.prefix(1).uppercased() + advice.dropFirst() + "." }
        return facts.prefix(1).uppercased() + facts.dropFirst() + " — " + advice + "."
    }
}
