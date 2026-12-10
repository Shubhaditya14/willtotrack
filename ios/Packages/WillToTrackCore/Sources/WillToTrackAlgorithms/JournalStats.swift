/// Journal insights (docs/ALGORITHMS.md §10), ported from research/…/metrics/journal.py and
/// checked against research/fixtures/journal.json.

/// SplitMix64 (Steele, Lea & Flood 2014): bit-identical to the Python version.
public struct SplitMix64: Sendable {
    public private(set) var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    public mutating func below(_ n: Int) -> Int {
        Int(next() % UInt64(n))
    }
}

/// Mean difference in an outcome between "yes" and "no" days with a 95% CI.
public struct GroupDifference: Equatable, Sendable {
    public var meanYes: Double
    public var meanNo: Double
    public var difference: Double
    public var ciLow: Double
    public var ciHigh: Double
    public var nYes: Int
    public var nNo: Int
    public var resamplesUsed: Int
}

public enum JournalStats {
    public static let minimumPerGroup = 10
    public static let blockLength = 7
    public static let resamples = 2000

    /// Yes-vs-no difference with a moving block bootstrap 95% percentile CI (Künsch 1989).
    /// One entry per day in date order. nil unless both groups have ≥ `minimumPerGroup` days.
    public static func groupDifference(isYes: [Bool], values: [Double], blockLength: Int = blockLength,
                                       resamples: Int = resamples, seed: UInt64 = 1) -> GroupDifference? {
        precondition(isYes.count == values.count, "isYes and values must have the same length")
        let yes = zip(values, isYes).filter(\.1).map(\.0)
        let no = zip(values, isYes).filter { !$0.1 }.map(\.0)
        guard yes.count >= minimumPerGroup, no.count >= minimumPerGroup else { return nil }
        let meanYes = mean(yes), meanNo = mean(no)

        let n = values.count
        let length = min(blockLength, n)
        let starts = n - length + 1
        let blocks = (n + length - 1) / length
        var rng = SplitMix64(seed: seed)
        var diffs: [Double] = []
        diffs.reserveCapacity(resamples)
        for _ in 0..<resamples {
            var sumYes = 0.0, sumNo = 0.0
            var countYes = 0, countNo = 0, taken = 0
            for _ in 0..<blocks {
                let start = rng.below(starts)
                for i in start..<(start + length) {
                    if taken == n { break }
                    if isYes[i] {
                        sumYes += values[i]
                        countYes += 1
                    } else {
                        sumNo += values[i]
                        countNo += 1
                    }
                    taken += 1
                }
            }
            if countYes > 0 && countNo > 0 {
                diffs.append(sumYes / Double(countYes) - sumNo / Double(countNo))
            }
        }
        diffs.sort()
        return GroupDifference(
            meanYes: meanYes, meanNo: meanNo, difference: meanYes - meanNo,
            ciLow: percentileLinear(diffs, 0.025), ciHigh: percentileLinear(diffs, 0.975),
            nYes: yes.count, nNo: no.count, resamplesUsed: diffs.count)
    }

    /// numpy's default ("linear") percentile of a sorted, non-empty array.
    public static func percentileLinear(_ sorted: [Double], _ q: Double) -> Double {
        let position = Double(sorted.count - 1) * q
        let lo = Int(position.rounded(.down))
        let hi = min(lo + 1, sorted.count - 1)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (position - Double(lo))
    }

    /// Consecutive logged days ending today (or yesterday if today isn't logged yet).
    /// Days are day numbers (e.g. days since 1970 in local time).
    public static func currentStreak(days: [Int], today: Int) -> Int {
        let logged = Set(days)
        var day = logged.contains(today) ? today : today - 1
        var streak = 0
        while logged.contains(day) {
            streak += 1
            day -= 1
        }
        return streak
    }

    /// Share of days in [firstDay, today] that were logged "yes".
    public static func consistency(days: [Int], firstDay: Int, today: Int) -> Double {
        guard today >= firstDay else { return 0 }
        let hits = Set(days.filter { $0 >= firstDay && $0 <= today })
        return Double(hits.count) / Double(today - firstDay + 1)
    }

    private static func mean(_ values: [Double]) -> Double {
        var total = 0.0
        for value in values { total += value }
        return total / Double(values.count)
    }
}
