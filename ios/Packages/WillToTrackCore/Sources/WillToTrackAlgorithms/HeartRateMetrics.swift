import Foundation

/// Shared heart-rate inputs, Banister TRIMP and HRR60 — ported from research/…/metrics
/// (heart_rate.py, trimp.py, recovery.py) and checked against research/fixtures.
public enum HeartRateMetrics {
    /// Tanaka, Monahan & Seals 2001: HRmax = 208 − 0.7 × age.
    public static func hrMaxTanaka(ageYears: Double) -> Double {
        208.0 - 0.7 * ageYears
    }

    /// Karvonen %HRR, clamped to [0, 1].
    public static func percentHRR(_ hr: Double, hrRest: Double, hrMax: Double) -> Double {
        precondition(hrMax > hrRest, "hrMax must exceed hrRest")
        return min(max((hr - hrRest) / (hrMax - hrRest), 0), 1)
    }

    /// Highest HR sustained across `minConsecutive` samples within `toleranceBPM` [OUR DESIGN].
    public static func observedHRMax(_ hr: [Double], minConsecutive: Int = 2,
                                     toleranceBPM: Double = 3) -> Double? {
        guard hr.count >= minConsecutive else { return nil }
        var best: Double?
        for start in 0...(hr.count - minConsecutive) {
            let window = hr[start..<(start + minConsecutive)]
            guard let lo = window.min(), let hi = window.max(), hi - lo <= toleranceBPM else { continue }
            best = max(best ?? lo, lo)
        }
        return best
    }

    public enum Sex: String, Sendable {
        case male, female

        /// Banister (a, b).
        var constants: (Double, Double) {
            switch self {
            case .male: (0.64, 1.92)
            case .female: (0.86, 1.67)
            }
        }
    }

    public struct TrimpResult: Equatable, Sendable {
        public var trimp: Double
        /// Minutes of valid (gap-capped) HR coverage.
        public var minutesCounted: Double
    }

    public static let defaultMaxGapSeconds = 120.0

    /// Banister TRIMP integrated per sample interval (interval HR = mean of endpoints; intervals
    /// longer than `maxGapSeconds` are missing data). Times must be ascending.
    public static func banisterTrimp(timesS: [Double], hr: [Double], hrRest: Double, hrMax: Double,
                                     sex: Sex, maxGapSeconds: Double = defaultMaxGapSeconds) -> TrimpResult {
        precondition(timesS.count == hr.count, "timesS and hr must have the same length")
        let (a, b) = sex.constants
        var trimp = 0.0, minutes = 0.0
        for i in timesS.indices.dropFirst() {
            let dt = timesS[i] - timesS[i - 1]
            precondition(dt >= 0, "timesS must be sorted ascending")
            guard dt > 0, dt <= maxGapSeconds else { continue }
            let x = percentHRR((hr[i - 1] + hr[i]) / 2, hrRest: hrRest, hrMax: hrMax)
            trimp += dt / 60 * x * a * exp(b * x)
            minutes += dt / 60
        }
        return TrimpResult(trimp: trimp, minutesCounted: minutes)
    }

    /// Peak HR in the window minus HR 60 s after the peak (Cole 1999); the HR at peak + 60 s is
    /// interpolated between bracketing samples ≤ `maxBracketGapS` apart, inside the window.
    public static func hrr60(timesS: [Double], hr: [Double], windowStartS: Double? = nil,
                             windowEndS: Double? = nil, maxBracketGapS: Double = 15) -> Double? {
        let lo = windowStartS ?? -.infinity, hi = windowEndS ?? .infinity
        let inside = timesS.indices.filter { timesS[$0] >= lo && timesS[$0] <= hi }
        guard !inside.isEmpty else { return nil }
        let t = inside.map { timesS[$0] }, h = inside.map { hr[$0] }
        // argmax: first index of the maximum (numpy semantics).
        var k = 0
        for i in h.indices where h[i] > h[k] { k = i }
        let target = t[k] + 60
        guard let j = t.firstIndex(where: { $0 >= target }) else { return nil }
        if t[j] == target { return h[k] - h[j] }
        guard j > 0, t[j] - t[j - 1] <= maxBracketGapS else { return nil }
        let fraction = (target - t[j - 1]) / (t[j] - t[j - 1])
        return h[k] - (h[j - 1] + fraction * (h[j] - h[j - 1]))
    }
}
