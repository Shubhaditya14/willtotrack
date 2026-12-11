import Foundation

/// Structured cardio (ALGORITHMS.md §11) — ported from research/…/metrics/cardio.py and checked
/// against research/fixtures/cardio.json. Times are seconds from the workout start.
public enum CardioMetrics {
    /// Lower edge of zones 1–5 as a fraction of HRR [OUR DESIGN — boundary choice].
    public static let defaultZoneBounds: [Double] = [0.5, 0.6, 0.7, 0.8, 0.9]

    static let targetLagMaxS = 90.0
    static let targetLagFraction = 1.0 / 3.0
    static let targetHitFraction = 0.5
    static let targetMinCoverage = 0.5
    static let paceMinDistanceM = 50.0
    static let overlapDuplicateFraction = 0.5

    public struct Span: Equatable, Hashable, Sendable {
        public var start: Double
        public var end: Double
        public init(start: Double, end: Double) {
            self.start = start
            self.end = end
        }
    }

    /// One of Apple's cumulative distance samples.
    public struct DistanceSample: Equatable, Sendable {
        public var start: Double
        public var end: Double
        public var meters: Double
        public init(start: Double, end: Double, meters: Double) {
            self.start = start
            self.end = end
            self.meters = meters
        }
    }

    // MARK: Zones

    /// Lower bpm edge of zones 1–5: HRrest + f · (HRmax − HRrest) (Karvonen 1957).
    public static func hrZones(hrRest: Double, hrMax: Double, bounds: [Double] = defaultZoneBounds) -> [Double] {
        precondition(hrMax > hrRest, "hrMax must exceed hrRest")
        precondition(bounds.count == 5 && zip(bounds, bounds.dropFirst()).allSatisfy { $0 < $1 }
                     && bounds[0] >= 0 && bounds[4] <= 1, "bounds must be 5 ascending fractions in [0, 1]")
        return bounds.map { hrRest + $0 * (hrMax - hrRest) }
    }

    /// Seconds in [below zone 1, zone 1 … zone 5]; TRIMP's interval rule, lower-inclusive zones.
    public static func timeInZones(timesS: [Double], hr: [Double], lowerBPM: [Double],
                                   maxGapSeconds: Double = HeartRateMetrics.defaultMaxGapSeconds) -> [Double] {
        precondition(lowerBPM.count == 5 && zip(lowerBPM, lowerBPM.dropFirst()).allSatisfy { $0 < $1 },
                     "lowerBPM must be 5 ascending values")
        var out = [Double](repeating: 0, count: 6)
        for (dt, h) in HeartRateMetrics.intervals(timesS: timesS, hr: hr, maxGapSeconds: maxGapSeconds) {
            out[lowerBPM.filter { $0 <= h }.count] += dt
        }
        return out
    }

    /// Zone number (0 = below zone 1) of one HR value.
    public static func zone(of hr: Double, lowerBPM: [Double]) -> Int {
        lowerBPM.filter { $0 <= hr }.count
    }

    // MARK: Time and distance helpers

    static func pausedBefore(_ t: Double, _ pauses: [Span]) -> Double {
        pauses.reduce(0) { $0 + max(0, min($1.end, t) - $1.start) }
    }

    static func activeToElapsed(_ active: Double, _ pauses: [Span]) -> Double {
        var t = active
        for p in pauses.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            guard p.start <= t else { break }
            t += p.end - p.start
        }
        return t
    }

    struct Knots {
        var times: [Double]
        var cum: [Double]
    }

    static func knots(_ samples: [DistanceSample]) -> Knots {
        var k = Knots(times: [0], cum: [0]), total = 0.0
        for s in samples.sorted(by: { ($0.start, $0.end, $0.meters) < ($1.start, $1.end, $1.meters) }) {
            if s.start > k.times.last! {
                k.times.append(s.start)
                k.cum.append(total)
            }
            total += s.meters
            k.times.append(max(s.end, s.start, k.times.last!))
            k.cum.append(total)
        }
        return k
    }

    /// numpy.interp semantics (clamped at both ends).
    static func distance(at t: Double, _ k: Knots) -> Double {
        if t < k.times[0] { return k.cum[0] }
        guard let j = k.times.lastIndex(where: { $0 <= t }), j < k.times.count - 1 else { return k.cum.last! }
        return k.cum[j] + (k.cum[j + 1] - k.cum[j]) / (k.times[j + 1] - k.times[j]) * (t - k.times[j])
    }

    static func time(atDistance d: Double, _ k: Knots) -> Double? {
        guard d <= k.cum.last! else { return nil }
        let i = k.cum.firstIndex(where: { $0 >= d }) ?? k.cum.count
        if i == 0 { return k.times[0] }
        let (t0, t1, c0, c1) = (k.times[i - 1], k.times[i], k.cum[i - 1], k.cum[i])
        return c1 == c0 ? t1 : t0 + (d - c0) / (c1 - c0) * (t1 - t0)
    }

    // MARK: Splits

    public struct Split: Equatable, Sendable {
        public var index: Int
        public var distanceM: Double
        /// Elapsed seconds minus pauses.
        public var seconds: Double
    }

    public static func splits(distance: [DistanceSample], pauses: [Span] = [], splitM: Double = 1000) -> [Split] {
        let k = knots(distance)
        let total = k.cum.last!
        var out: [Split] = [], prevT = 0.0, prevD = 0.0, n = 1
        func active(_ t: Double) -> Double { t - pausedBefore(t, pauses) }
        while Double(n) * splitM <= total + 1e-9 {
            guard let t = time(atDistance: Double(n) * splitM, k) else { break }
            out.append(Split(index: n, distanceM: splitM, seconds: active(t) - active(prevT)))
            prevT = t
            prevD = Double(n) * splitM
            n += 1
        }
        if total - prevD > 1e-9 {
            let t = k.times.last!
            out.append(Split(index: n, distanceM: total - prevD, seconds: active(t) - active(prevT)))
        }
        return out
    }

    // MARK: Interval steps

    public enum Goal: Equatable, Sendable {
        /// Active seconds.
        case time(Double)
        case distance(Double)
        case open
    }

    /// Each planned step's window rebuilt from its goal [OUR DESIGN]; nil = not aligned.
    public static func stepWindows(goals: [Goal], durationS: Double, pauses: [Span] = [],
                                   distance: [DistanceSample] = []) -> [Span?] {
        let k = knots(distance)
        var out: [Span?] = [], t = 0.0, lost = false
        for (i, goal) in goals.enumerated() {
            if lost || t >= durationS {
                out.append(nil)
                continue
            }
            var end: Double
            switch goal {
            case .time(let seconds):
                end = activeToElapsed(t - pausedBefore(t, pauses) + seconds, pauses)
            case .distance(let meters):
                end = time(atDistance: Self.distance(at: t, k) + meters, k) ?? durationS
            case .open where i == goals.count - 1:
                end = durationS
            case .open:
                out.append(nil)
                lost = true
                continue
            }
            end = min(end, durationS)
            out.append(Span(start: t, end: end))
            t = end
        }
        return out
    }

    public struct HRTargetResult: Equatable, Sendable {
        public var scoredS: Double
        public var inFraction: Double?
        public var belowFraction: Double?
        public var aboveFraction: Double?
        public var meanHR: Double?
        public var hit: Bool?
    }

    /// Time in [low, high] bpm over a step after skipping min(90 s, ⅓ step) of HR lag [OUR DESIGN].
    public static func hrTargetResult(timesS: [Double], hr: [Double], startS: Double, endS: Double,
                                      low: Double, high: Double,
                                      maxGapSeconds: Double = HeartRateMetrics.defaultMaxGapSeconds) -> HRTargetResult {
        precondition(high >= low, "high must be ≥ low")
        let w0 = startS + min(targetLagMaxS, targetLagFraction * (endS - startS))
        var out = HRTargetResult(scoredS: 0)
        guard timesS.count >= 2, endS > w0 else { return out }
        var scored = 0.0, inside = 0.0, below = 0.0, above = 0.0, weighted = 0.0
        for i in timesS.indices.dropFirst() {
            let dt = timesS[i] - timesS[i - 1], mid = (timesS[i - 1] + timesS[i]) / 2
            guard dt > 0, dt <= maxGapSeconds, mid >= w0, mid < endS else { continue }
            let h = (hr[i - 1] + hr[i]) / 2
            scored += dt
            weighted += dt * h
            if h >= low && h <= high { inside += dt }
            if h < low { below += dt }
            if h > high { above += dt }
        }
        out.scoredS = scored
        guard scored > 0 else { return out }
        out.inFraction = inside / scored
        out.belowFraction = below / scored
        out.aboveFraction = above / scored
        out.meanHR = weighted / scored
        if scored >= targetMinCoverage * (endS - w0) { out.hit = inside / scored >= targetHitFraction }
        return out
    }

    public struct PaceTargetResult: Equatable, Sendable {
        public var distanceM: Double
        public var paceSPerKm: Double?
        public var hit: Bool?
    }

    public static func paceTargetResult(distance samples: [DistanceSample], pauses: [Span], startS: Double, endS: Double,
                                        fastSPerKm: Double, slowSPerKm: Double) -> PaceTargetResult {
        precondition(slowSPerKm >= fastSPerKm, "slow pace must be ≥ fast pace (seconds per km)")
        let k = knots(samples)
        let meters = Self.distance(at: endS, k) - Self.distance(at: startS, k)
        let active = (endS - pausedBefore(endS, pauses)) - (startS - pausedBefore(startS, pauses))
        guard meters >= paceMinDistanceM, active > 0 else { return PaceTargetResult(distanceM: meters) }
        let pace = active / (meters / 1000)
        return PaceTargetResult(distanceM: meters, paceSPerKm: pace, hit: pace >= fastSPerKm && pace <= slowSPerKm)
    }

    // MARK: Overlapping workouts

    public struct OverlapInput: Sendable {
        public var startS: Double
        public var endS: Double
        /// HR minutes ÷ workout minutes.
        public var coverage: Double
        public init(startS: Double, endS: Double, coverage: Double) {
            self.startS = startS
            self.endS = endS
            self.coverage = coverage
        }
    }

    public struct OverlapResult: Equatable, Sendable {
        public var duplicate: Bool
        /// Windows already counted by another workout — drop HR inside them.
        public var exclude: [Span]
    }

    /// Count overlapping workouts once [OUR DESIGN]: priority = coverage, length, earlier, order.
    public static func dedupeOverlaps(_ workouts: [OverlapInput]) -> [OverlapResult] {
        let order = workouts.indices.sorted { a, b in
            let (x, y) = (workouts[a], workouts[b])
            if x.coverage != y.coverage { return x.coverage > y.coverage }
            if x.endS - x.startS != y.endS - y.startS { return x.endS - x.startS > y.endS - y.startS }
            if x.startS != y.startS { return x.startS < y.startS }
            return a < b
        }
        var kept: [Int] = []
        var out = [OverlapResult](repeating: OverlapResult(duplicate: false, exclude: []), count: workouts.count)
        for i in order {
            let w = workouts[i]
            let windows = kept.compactMap { k -> Span? in
                let a = max(w.startS, workouts[k].startS), b = min(w.endS, workouts[k].endS)
                return b > a ? Span(start: a, end: b) : nil
            }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
            var merged: [Span] = []
            for s in windows {
                if let last = merged.last, s.start <= last.end {
                    merged[merged.count - 1].end = max(last.end, s.end)
                } else {
                    merged.append(s)
                }
            }
            let overlap = merged.reduce(0) { $0 + $1.end - $1.start }
            let duration = w.endS - w.startS
            let duplicate = duration > 0 && overlap >= overlapDuplicateFraction * duration
            out[i] = OverlapResult(duplicate: duplicate, exclude: merged)
            if !duplicate { kept.append(i) }
        }
        return out
    }
}

extension HeartRateMetrics {
    /// Consecutive-sample intervals (seconds, interval HR = mean of endpoints); gaps dropped.
    public static func intervals(timesS: [Double], hr: [Double], maxGapSeconds: Double) -> [(Double, Double)] {
        precondition(timesS.count == hr.count, "timesS and hr must have the same length")
        var out: [(Double, Double)] = []
        for i in timesS.indices.dropFirst() {
            let dt = timesS[i] - timesS[i - 1]
            precondition(dt >= 0, "timesS must be sorted ascending")
            guard dt > 0, dt <= maxGapSeconds else { continue }
            out.append((dt, (hr[i - 1] + hr[i]) / 2))
        }
        return out
    }

    /// Edwards 1993 TRIMP: minutes in 50–60 … 90–100 % HRmax × weights 1–5 (lower-inclusive,
    /// ≥ 100 % → 5, < 50 % → 0); same interval rule as Banister.
    public static func edwardsTrimp(timesS: [Double], hr: [Double], hrMax: Double,
                                    maxGapSeconds: Double = defaultMaxGapSeconds) -> TrimpResult {
        let edges = [0.5, 0.6, 0.7, 0.8, 0.9]
        var trimp = 0.0, minutes = 0.0
        for (dt, h) in intervals(timesS: timesS, hr: hr, maxGapSeconds: maxGapSeconds) {
            trimp += dt / 60 * Double(edges.filter { $0 <= h / hrMax }.count)
            minutes += dt / 60
        }
        return TrimpResult(trimp: trimp, minutesCounted: minutes)
    }
}
