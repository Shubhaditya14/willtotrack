import Foundation

/// Daily metrics math (ALGORITHMS.md §2, §3, §4, §1b, §4b, §5), ported from research/…/metrics
/// (load.py, hrv.py, recovery.py, scores.py) and checked against research/fixtures.
public enum LoadModel {
    public static let tauFitnessDays = 42.0
    public static let tauFatigueDays = 7.0

    /// Normalized EWMA fitness/fatigue (Banister 1975 systems model, CTL/ATL form).
    /// One value per consecutive day (rest days 0). Form_t = Fitness_{t−1} − Fatigue_{t−1}.
    public static func fitnessFatigue(dailyLoad: [Double], tauFitness: Double = tauFitnessDays,
                                      tauFatigue: Double = tauFatigueDays, initialFitness: Double = 0,
                                      initialFatigue: Double = 0) -> (fitness: [Double], fatigue: [Double], form: [Double]) {
        var fitness: [Double] = [], fatigue: [Double] = [], form: [Double] = []
        var f = initialFitness, g = initialFatigue
        for load in dailyLoad {
            form.append(f - g)
            f += (load - f) / tauFitness
            g += (load - g) / tauFatigue
            fitness.append(f)
            fatigue.append(g)
        }
        return (fitness, fatigue, form)
    }

    /// Foster 2001: CR-10 session RPE × minutes.
    public static func sessionRPELoad(rpe: Double, minutes: Double) -> Double {
        precondition((0...10).contains(rpe) && minutes >= 0, "RPE must be 0–10 and minutes ≥ 0")
        return rpe * minutes
    }
}

/// 7-day ln-HRV vs a 60-day personal baseline ± 0.5 SD (Plews 2012/2013, Buchheit 2014).
public enum HRVBaseline {
    public struct Result: Equatable, Sendable {
        public var rollingMean: [Double?]
        public var baselineMean: [Double?]
        public var baselineSD: [Double?]
        public var lower: [Double?]
        public var upper: [Double?]
        /// −1 below the band, +1 above, 0 inside or undefined.
        public var flag: [Int]
    }

    /// One ln(HRV) per consecutive day, nil where there's no measurement. Baseline excludes today.
    public static func compute(dailyLnHRV x: [Double?], rollingDays: Int = 7, rollingMinDays: Int = 3,
                               baselineDays: Int = 60, baselineMinDays: Int = 14,
                               swcFactor: Double = 0.5) -> Result {
        func window(_ endExclusive: Int, _ days: Int) -> [Double] {
            x[max(0, endExclusive - days)..<endExclusive].compactMap { $0 }
        }
        var result = Result(rollingMean: [], baselineMean: [], baselineSD: [], lower: [], upper: [], flag: [])
        for t in x.indices {
            let roll = window(t + 1, rollingDays)
            let base = window(t, baselineDays)
            let rolling = roll.count >= rollingMinDays ? mean(roll) : nil
            let baseMean = base.count >= baselineMinDays ? mean(base) : nil
            let baseSD = base.count >= max(baselineMinDays, 2) ? sampleSD(base) : nil
            let lower = baseMean.flatMap { m in baseSD.map { m - swcFactor * $0 } }
            let upper = baseMean.flatMap { m in baseSD.map { m + swcFactor * $0 } }
            var flag = 0
            if let rolling, let lower, let upper {
                flag = rolling < lower ? -1 : rolling > upper ? 1 : 0
            }
            result.rollingMean.append(rolling)
            result.baselineMean.append(baseMean)
            result.baselineSD.append(baseSD)
            result.lower.append(lower)
            result.upper.append(upper)
            result.flag.append(flag)
        }
        return result
    }

    /// Mean and sample SD (ddof 1) over the previous `days` (today excluded) — also used for the
    /// RHR and sleep baselines, which mirror the HRV baseline window.
    public static func previousWindow(_ x: [Double?], at t: Int, days: Int = 60,
                                      minDays: Int = 14) -> (mean: Double, sd: Double)? {
        let w = x[max(0, t - days)..<t].compactMap { $0 }
        guard w.count >= max(minDays, 2) else { return nil }
        return (mean(w), sampleSD(w))
    }

    static func mean(_ values: [Double]) -> Double {
        var total = 0.0
        for v in values { total += v }
        return total / Double(values.count)
    }

    static func sampleSD(_ values: [Double]) -> Double {
        let m = mean(values)
        var squares = 0.0
        for v in values { squares += (v - m) * (v - m) }
        return (squares / Double(values.count - 1)).squareRoot()
    }
}

/// Draft recovery score (ALGORITHMS.md §4) [OUR DESIGN — draft].
public enum Recovery {
    public static let zClamp = 3.0

    /// (value − mean) / sd clamped to ±3; nil if anything is missing or sd ≤ 0.
    public static func zScore(_ value: Double?, mean: Double?, sd: Double?) -> Double? {
        guard let value, let mean, let sd, sd > 0, value.isFinite, mean.isFinite else { return nil }
        return min(zClamp, max(-zClamp, (value - mean) / sd))
    }

    public struct Result: Equatable, Sendable {
        /// 0–100.
        public var score: Double?
        /// Signed so higher = better recovered: +HRV z, −RHR z, min(0, sleep z).
        public var hrv: Double?
        public var rhr: Double?
        public var sleep: Double?
    }

    /// 100 · Φ(weighted mean of available components); missing ones are dropped and the weights
    /// renormalised; nil if all are missing. Equal weights by default.
    public static func score(hrvZ: Double?, rhrZ: Double?, sleepZ: Double?,
                             weights: (hrv: Double, rhr: Double, sleep: Double) = (1, 1, 1)) -> Result {
        let hrv = hrvZ, rhr = rhrZ.map { -$0 }, sleep = sleepZ.map { min(0, $0) }
        var numerator = 0.0, denominator = 0.0
        for (z, w) in [(hrv, weights.hrv), (rhr, weights.rhr), (sleep, weights.sleep)] {
            if let z {
                numerator += w * z
                denominator += w
            }
        }
        guard denominator > 0 else { return Result(score: nil, hrv: hrv, rhr: rhr, sleep: sleep) }
        let zbar = numerator / denominator
        return Result(score: 100 * 0.5 * (1 + erf(zbar / 2.0.squareRoot())), hrv: hrv, rhr: rhr, sleep: sleep)
    }
}

/// Today-dial scores (ALGORITHMS.md §1b, §4b) [OUR DESIGN].
public enum DailyScores {
    public static let strainMinTrainingDays = 14
    public static let sleepMinNights = 14
    public static let sleepFloorMinutes = 420.0
    public static let sleepValidMinutes = 180.0
    public static let srpeMinPairs = 10

    public struct Score: Equatable, Sendable {
        public var value: Double?
        public var reference: Double?
        /// > 0 while calibrating ("Calibrating — N more …").
        public var calibratingRemaining: Int
    }

    /// 100 · ln(1+load)/ln(1+P95 of previous 90 days' training loads), capped at 100.
    public static func strain(load: Double, previousLoads: [Double]) -> Score {
        let training = previousLoads.filter { $0 > 0 }.sorted()
        guard training.count >= strainMinTrainingDays else {
            return Score(value: nil, reference: nil, calibratingRemaining: strainMinTrainingDays - training.count)
        }
        let reference = JournalStats.percentileLinear(training, 0.95)
        let value = min(100, 100 * log1p(max(load, 0)) / log1p(reference))
        return Score(value: value, reference: reference, calibratingRemaining: 0)
    }

    /// Sleep need (min) = max(7 h, median of previous 60 valid nights ≥ 3 h).
    public static func sleepNeed(previousAsleepMinutes: [Double]) -> Score {
        let nights = previousAsleepMinutes.filter { $0 >= sleepValidMinutes }.sorted()
        guard nights.count >= sleepMinNights else {
            return Score(value: nil, reference: nil, calibratingRemaining: sleepMinNights - nights.count)
        }
        return Score(value: max(sleepFloorMinutes, JournalStats.percentileLinear(nights, 0.5)),
                     reference: nil, calibratingRemaining: 0)
    }

    public static func sleepScore(asleepMinutes: Double?, needMinutes: Double?) -> Double? {
        guard let asleepMinutes, let needMinutes, needMinutes > 0 else { return nil }
        return 100 * asleepMinutes / needMinutes
    }

    /// TRIMP ≈ k · sRPE (fit through the origin) from (sRPE, TRIMP) pairs; nil until 10 pairs.
    public static func srpeTrimpFactor(pairs: [(srpe: Double, trimp: Double)]) -> Double? {
        let usable = pairs.filter { $0.srpe > 0 && $0.trimp >= 0 }
        guard usable.count >= srpeMinPairs else { return nil }
        var cross = 0.0, square = 0.0
        for pair in usable {
            cross += pair.srpe * pair.trimp
            square += pair.srpe * pair.srpe
        }
        return cross / square
    }
}

/// Day-by-day daily_metrics values, ported from research/…/metrics/daily.py (fixtures daily.json).
public enum DailySeries {
    public struct Day: Equatable, Sendable {
        public var fitness, fatigue, form: Double
        public var hrvRolling, hrvBaseline, hrvBaselineSD, hrvLower, hrvUpper: Double?
        public var hrvFlag: Int
        public var rhrBaseline, rhrBaselineSD, sleepBaseline, sleepBaselineSD: Double?
        public var recovery: Recovery.Result
        /// > 0 = HRV nights still needed before recovery is scored.
        public var recoveryCalibrating: Int
        public var strain: DailyScores.Score
        public var sleepNeed: DailyScores.Score
        public var sleepScore: Double?
    }

    /// One entry per consecutive day: Apple resting HR, nightly mean ln(SDNN) during sleep, asleep
    /// minutes of the night ending that morning, daily load (TRIMP AU, rest days 0).
    /// Recovery stays nil until the HRV baseline exists — never scored from RHR/sleep alone.
    public static func compute(rhr: [Double?], lnHRV: [Double?], sleepMinutes: [Double?],
                               load: [Double]) -> [Day] {
        precondition(rhr.count == load.count && lnHRV.count == load.count && sleepMinutes.count == load.count,
                     "all inputs need one value per day")
        let ff = LoadModel.fitnessFatigue(dailyLoad: load)
        let hb = HRVBaseline.compute(dailyLnHRV: lnHRV)
        return load.indices.map { t in
            let rhrBase = HRVBaseline.previousWindow(rhr, at: t)
            let sleepBase = HRVBaseline.previousWindow(sleepMinutes, at: t)
            let hrvNights = lnHRV[max(0, t - 60)..<t].compactMap { $0 }.count
            let recovery: Recovery.Result
            if let mean = hb.baselineMean[t], let sd = hb.baselineSD[t] {
                recovery = Recovery.score(hrvZ: Recovery.zScore(lnHRV[t], mean: mean, sd: sd),
                                          rhrZ: Recovery.zScore(rhr[t], mean: rhrBase?.mean, sd: rhrBase?.sd),
                                          sleepZ: Recovery.zScore(sleepMinutes[t], mean: sleepBase?.mean, sd: sleepBase?.sd))
            } else {
                recovery = Recovery.Result(score: nil, hrv: nil, rhr: nil, sleep: nil)
            }
            let need = DailyScores.sleepNeed(previousAsleepMinutes: sleepMinutes[max(0, t - 60)..<t].compactMap { $0 })
            return Day(fitness: ff.fitness[t], fatigue: ff.fatigue[t], form: ff.form[t],
                       hrvRolling: hb.rollingMean[t], hrvBaseline: hb.baselineMean[t], hrvBaselineSD: hb.baselineSD[t],
                       hrvLower: hb.lower[t], hrvUpper: hb.upper[t], hrvFlag: hb.flag[t],
                       rhrBaseline: rhrBase?.mean, rhrBaselineSD: rhrBase?.sd,
                       sleepBaseline: sleepBase?.mean, sleepBaselineSD: sleepBase?.sd,
                       recovery: recovery,
                       recoveryCalibrating: hb.baselineMean[t] != nil ? 0 : max(1, 14 - hrvNights),
                       strain: DailyScores.strain(load: load[t], previousLoads: Array(load[max(0, t - 90)..<t])),
                       sleepNeed: need,
                       sleepScore: DailyScores.sleepScore(asleepMinutes: sleepMinutes[t], needMinutes: need.value))
        }
    }
}
