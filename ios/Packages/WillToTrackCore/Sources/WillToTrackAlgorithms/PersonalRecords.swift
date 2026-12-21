import Foundation

/// Estimated 1RM (ALGORITHMS.md §9) — ported from research/…/metrics/strength.py, checked
/// against research/fixtures/strength.json.
public enum StrengthMetrics {
    public static let maxE1RMReps = 10

    /// Epley 1985: w · (1 + reps/30); reps = 1 → w; nil above 10 reps.
    public static func e1RMEpley(weight: Double, reps: Int) -> Double? {
        precondition(weight >= 0 && reps >= 1, "weight must be ≥ 0 and reps ≥ 1")
        guard reps <= maxE1RMReps else { return nil }
        return reps == 1 ? weight : weight * (1 + Double(reps) / 30)
    }

    /// Brzycki 1993: w · 36 / (37 − reps); nil above 10 reps.
    public static func e1RMBrzycki(weight: Double, reps: Int) -> Double? {
        precondition(weight >= 0 && reps >= 1, "weight must be ≥ 0 and reps ≥ 1")
        guard reps <= maxE1RMReps else { return nil }
        return weight * 36 / (37 - Double(reps))
    }
}

/// Personal records per exercise (ALGORITHMS.md §9b [OUR DESIGN]). Pure: recomputed from the
/// whole history every time a set changes, so editing an old session fixes every PR after it.
public enum PersonalRecords {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case heaviestWeight = "heaviest_weight"
        case e1rm
        case repsAtWeight = "reps_at_weight"
        case setVolume = "set_volume"
        case longestHold = "longest_hold"
        case sessionVolume = "session_volume"
    }

    public enum Tracking: Sendable {
        case weightReps
        /// Weight is the assistance as negative kg: "heaviest" = least assistance.
        case assisted
        case duration
    }

    /// A completed set of one exercise.
    public struct SetInput: Sendable {
        public var id: String
        public var sessionID: String
        public var sessionStart: Date
        public var endedAt: Date
        public var isWarmup: Bool
        public var weightKg: Double?
        public var reps: Int?
        public var durationSeconds: Double?

        public init(id: String, sessionID: String, sessionStart: Date, endedAt: Date, isWarmup: Bool,
                    weightKg: Double?, reps: Int?, durationSeconds: Double?) {
            self.id = id
            self.sessionID = sessionID
            self.sessionStart = sessionStart
            self.endedAt = endedAt
            self.isWarmup = isWarmup
            self.weightKg = weightKg
            self.reps = reps
            self.durationSeconds = durationSeconds
        }
    }

    /// One PR: the session's best for a kind beat everything before that session.
    public struct Record: Equatable, Sendable {
        public var kind: Kind
        public var sessionID: String
        public var setID: String
        public var value: Double
        public var previous: Double
        /// reps_at_weight: the weight.
        public var weightKg: Double?
        public var achievedAt: Date
    }

    /// All-time best (exercise screen PR table).
    public struct Best: Equatable, Sendable {
        public var kind: Kind
        public var value: Double
        public var weightKg: Double?
        public var setID: String
        public var sessionID: String
        public var achievedAt: Date
    }

    struct Key: Hashable, Comparable {
        var kind: Kind
        /// Centi-kg for reps_at_weight.
        var weight: Int?

        static func < (a: Key, b: Key) -> Bool {
            let ka = Kind.allCases.firstIndex(of: a.kind)!, kb = Kind.allCases.firstIndex(of: b.kind)!
            return ka != kb ? ka < kb : (a.weight ?? 0) < (b.weight ?? 0)
        }
    }

    static let epsilon = 1e-9

    /// Per-set values that can be records (session volume is summed separately).
    static func values(_ s: SetInput, _ tracking: Tracking) -> [(Key, Double)] {
        guard !s.isWarmup else { return [] }
        switch tracking {
        case .duration:
            guard let d = s.durationSeconds, d > 0 else { return [] }
            return [(Key(kind: .longestHold), d)]
        case .assisted:
            guard let r = s.reps, r >= 1 else { return [] }
            let w = s.weightKg ?? 0
            return [(Key(kind: .heaviestWeight), w), (Key(kind: .repsAtWeight, weight: centi(w)), Double(r))]
        case .weightReps:
            guard let r = s.reps, r >= 1 else { return [] }
            let w = s.weightKg ?? 0
            var out: [(Key, Double)] = [(Key(kind: .repsAtWeight, weight: centi(w)), Double(r))]
            if w > 0 {
                out.append((Key(kind: .heaviestWeight), w))
                out.append((Key(kind: .setVolume), w * Double(r)))
                if let e = StrengthMetrics.e1RMEpley(weight: w, reps: r) { out.append((Key(kind: .e1rm), e)) }
            }
            return out
        }
    }

    static func centi(_ kg: Double) -> Int { Int((kg * 100).rounded()) }

    /// Each session's best per key, in session order (sessions by start, sets by end time).
    static func sessionBests(_ sets: [SetInput], _ tracking: Tracking) -> [(sets: [SetInput], best: [Key: (Double, SetInput)])] {
        let bySession = Dictionary(grouping: sets.filter { !$0.isWarmup }, by: \.sessionID)
        return bySession.values
            .sorted { ($0[0].sessionStart, $0[0].sessionID) < ($1[0].sessionStart, $1[0].sessionID) }
            .map { group in
                let ordered = group.sorted { ($0.endedAt, $0.id) < ($1.endedAt, $1.id) }
                var best: [Key: (Double, SetInput)] = [:]
                var volume = 0.0, volumeSet: SetInput?
                for s in ordered {
                    for (key, v) in values(s, tracking) where best[key].map({ v > $0.0 + epsilon }) ?? true {
                        best[key] = (v, s)
                    }
                    if tracking == .weightReps, let w = s.weightKg, w > 0, let r = s.reps, r >= 1 {
                        volume += w * Double(r)
                        volumeSet = s
                    }
                }
                if let volumeSet { best[Key(kind: .sessionVolume)] = (volume, volumeSet) }
                return (ordered, best)
            }
    }

    /// PRs: a session's best for a kind beats the best of all earlier sessions. The first session
    /// with this exercise is a baseline (no PRs); a kind with no earlier value is a baseline for
    /// that kind (e.g. reps at a weight never done before); ties aren't PRs; warm-ups never count.
    public static func detect(_ sets: [SetInput], tracking: Tracking) -> [Record] {
        var best: [Key: Double] = [:]
        var records: [Record] = []
        var isFirst = true
        for (_, sessionBest) in sessionBests(sets, tracking) where !sessionBest.isEmpty {
            if !isFirst {
                for key in sessionBest.keys.sorted() {
                    let (value, set) = sessionBest[key]!
                    guard let previous = best[key], value > previous + epsilon else { continue }
                    records.append(Record(kind: key.kind, sessionID: set.sessionID, setID: set.id, value: value,
                                          previous: previous, weightKg: key.weight.map { Double($0) / 100 },
                                          achievedAt: set.endedAt))
                }
            }
            for (key, (value, _)) in sessionBest { best[key] = max(best[key] ?? value, value) }
            isFirst = false
        }
        return records
    }

    /// All-time best per kind (first time it was reached).
    public static func bests(_ sets: [SetInput], tracking: Tracking) -> [Best] {
        var best: [Key: Best] = [:]
        for (_, sessionBest) in sessionBests(sets, tracking) {
            for (key, (value, set)) in sessionBest where best[key].map({ value > $0.value + epsilon }) ?? true {
                best[key] = Best(kind: key.kind, value: value, weightKg: key.weight.map { Double($0) / 100 },
                                 setID: set.id, sessionID: set.sessionID, achievedAt: set.endedAt)
            }
        }
        return best.keys.sorted().compactMap { best[$0] }
    }
}
