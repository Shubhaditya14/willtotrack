/// Per-set physiological cost (docs/ALGORITHMS.md §6) [OUR DESIGN], ported from
/// research/…/metrics/set_cost.py and checked against research/fixtures/set_cost.json.
/// Every set gets either its numbers or a quality reason — never a guessed value.
public enum SetCost {
    public static let baselineSeconds = 30.0
    public static let minBaselineSamples = 2
    public static let recoveryTailSeconds = 120.0
    public static let maxGapSeconds = 30.0
    public static let minWindowSamples = 3
    public static let spikeBPM = 25.0
    public static let spikeWithinSeconds = 10.0
    public static let driftFloor = 0.05

    public enum Quality: String, Sendable, CaseIterable {
        case noStart = "no_start"
        case sparseHR = "sparse_hr"
        case noBaseline = "no_baseline"
        case hrSpike = "hr_spike"

        public var reason: String {
            switch self {
            case .noStart: "No start time — tap the set number ▸ Start set."
            case .sparseHR: "Too few heart-rate samples during the set."
            case .noBaseline: "No heart rate in the 30 s before the set."
            case .hrSpike: "Implausible heart-rate jump (optical sensor artefact)."
            }
        }
    }

    public struct SetInput: Sendable, Equatable {
        public var startS: Double?
        public var endS: Double
        /// Identifies "the same set" for drift: exercise + weight + reps.
        public var key: String

        public init(startS: Double?, endS: Double, key: String) {
            self.startS = startS
            self.endS = endS
            self.key = key
        }
    }

    public struct Result: Sendable, Equatable {
        public var riseBPM: Double?
        public var costHRRMin: Double?
        public var hrr60BPM: Double?
        public var drift: Double?
        public var baselineBPM: Double?
        public var peakBPM: Double?
        public var samples: Int
        public var quality: Quality?

        static func empty(_ quality: Quality?, samples: Int = 0) -> Result {
            Result(riseBPM: nil, costHRRMin: nil, hrr60BPM: nil, drift: nil, baselineBPM: nil,
                   peakBPM: nil, samples: samples, quality: quality)
        }
    }

    /// Sets in time order; HR samples ascending, seconds on the same clock as the sets.
    public static func compute(sets: [SetInput], timesS: [Double], hr: [Double], hrRest: Double,
                               hrMax: Double) -> [Result] {
        precondition(timesS.count == hr.count, "timesS and hr must have the same length")
        var results = sets.indices.map { i -> Result in
            var windowEnd = sets[i].endS + recoveryTailSeconds
            if i + 1 < sets.count {
                windowEnd = min(windowEnd, sets[i + 1].startS ?? sets[i + 1].endS)
            }
            return one(sets[i], windowEnd: windowEnd, t: timesS, h: hr, hrRest: hrRest, hrMax: hrMax)
        }
        var reference: [String: Double] = [:]
        for i in sets.indices where results[i].quality == nil {
            guard let cost = results[i].costHRRMin else { continue }
            if let ref = reference[sets[i].key] {
                results[i].drift = cost / ref
            } else if cost >= driftFloor {
                reference[sets[i].key] = cost
                results[i].drift = 1.0
            }
        }
        return results
    }

    private static func one(_ set: SetInput, windowEnd: Double, t: [Double], h: [Double],
                            hrRest: Double, hrMax: Double) -> Result {
        guard let start = set.startS else { return .empty(.noStart) }
        let inside = t.indices.filter { t[$0] >= start && t[$0] <= windowEnd }
        let ti = inside.map { t[$0] }, hi = inside.map { h[$0] }
        let working = ti.filter { $0 <= set.endS }
        let points = [start] + working + [set.endS]
        let maxGap = working.isEmpty ? set.endS - start
            : zip(points.dropFirst(), points).map { $0 - $1 }.max() ?? 0
        if ti.count < minWindowSamples || working.isEmpty || maxGap > maxGapSeconds {
            return .empty(.sparseHR, samples: ti.count)
        }
        let base = t.indices.filter { t[$0] >= start - baselineSeconds && t[$0] < start }.map { h[$0] }
        if base.count < minBaselineSamples { return .empty(.noBaseline, samples: ti.count) }
        let span = t.indices.filter { t[$0] >= start - baselineSeconds && t[$0] <= windowEnd }
        for (a, b) in zip(span, span.dropFirst())
        where t[b] - t[a] <= spikeWithinSeconds && abs(h[b] - h[a]) >= spikeBPM {
            return .empty(.hrSpike, samples: ti.count)
        }

        var baseSum = 0.0
        for value in base { baseSum += value }
        let baseline = baseSum / Double(base.count)
        let peak = hi.max() ?? baseline
        let xBase = HeartRateMetrics.percentHRR(baseline, hrRest: hrRest, hrMax: hrMax)
        var cost = 0.0
        for i in ti.indices.dropFirst() {
            let dt = ti[i] - ti[i - 1]
            guard dt > 0, dt <= maxGapSeconds else { continue }
            let x = (HeartRateMetrics.percentHRR(hi[i - 1], hrRest: hrRest, hrMax: hrMax)
                     + HeartRateMetrics.percentHRR(hi[i], hrRest: hrRest, hrMax: hrMax)) / 2
            cost += dt / 60 * max(0, x - xBase)
        }
        return Result(riseBPM: peak - baseline, costHRRMin: cost,
                      hrr60BPM: HeartRateMetrics.hrr60(timesS: t, hr: h, windowStartS: start, windowEndS: windowEnd),
                      drift: nil, baselineBPM: baseline, peakBPM: peak, samples: ti.count, quality: nil)
    }
}
