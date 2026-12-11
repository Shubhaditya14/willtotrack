import Foundation
import WillToTrackModels

nonisolated enum CardioFormat {
    /// "4:00", "1:05:00".
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "4:45 /km".
    static func pace(_ secondsPerKm: Double) -> String {
        duration(secondsPerKm) + " /km"
    }

    static func distance(_ meters: Double) -> String {
        meters >= 1000 ? (meters / 1000).formatted(.number.precision(.fractionLength(0...2))) + " km"
            : "\(Int(meters.rounded())) m"
    }

    static func goal(_ g: CardioPlan.Goal) -> String {
        switch g {
        case .open: "Open"
        case .time(let s): duration(s)
        case .distance(let m): distance(m)
        }
    }

    static func bpm(_ r: ClosedRange<Double>) -> String {
        "\(Int(r.lowerBound.rounded()))–\(Int(r.upperBound.rounded())) bpm"
    }

    static func target(_ t: CardioPlan.Target, zones: HeartRateZones?) -> String? {
        switch t {
        case .none:
            return nil
        case .zone(let n):
            return "Zone \(n)" + (CardioWorkoutKit.bpmRange(t, zones: zones).map { " · " + bpm($0) } ?? "")
        case .heartRate(let low, let high):
            return bpm(low...high)
        case .percentHRMax(let low, let high):
            let pct = "\(Int((low * 100).rounded()))–\(Int((high * 100).rounded())) % HRmax"
            return CardioWorkoutKit.bpmRange(t, zones: zones).map { bpm($0) + " (\(pct))" } ?? pct
        case .pace(let fast, let slow):
            return "Pace \(duration(fast))–\(duration(slow)) /km"
        }
    }

    /// "Warm-up 10:00 · 4 × (Work 4:00 + Recovery 3:00) · Cool-down".
    static func summary(_ p: CardioPlan) -> String {
        var parts: [String] = []
        if let w = p.warmup { parts.append("Warm-up \(goal(w.goal))") }
        for b in p.blocks where !b.steps.isEmpty {
            let inner = b.steps.map { "\($0.kind.title) \(goal($0.goal))" }.joined(separator: " + ")
            parts.append(b.iterations > 1 ? "\(b.iterations) × (\(inner))" : inner)
        }
        if let c = p.cooldown { parts.append("Cool-down \(goal(c.goal))") }
        return parts.joined(separator: " · ")
    }

    static func planned(_ p: CardioPlan) -> String {
        let (s, complete) = p.plannedSeconds
        return (complete ? "" : "≥ ") + duration(s)
    }

    /// Stored form of a goal / target in cardio_step.
    static func storedGoal(_ g: CardioPlan.Goal) -> String {
        switch g {
        case .open: "open"
        case .time(let s): "time \(Int(s.rounded())) s"
        case .distance(let m): "distance \(Int(m.rounded())) m"
        }
    }

    static func storedTarget(_ t: CardioPlan.Target) -> String? {
        switch t {
        case .heartRate(let low, let high): "hr \(Int(low.rounded()))–\(Int(high.rounded())) bpm"
        case .pace(let fast, let slow): "pace \(Int(fast.rounded()))–\(Int(slow.rounded())) s/km"
        case .zone(let n): "zone \(n)"
        case .percentHRMax(let low, let high): "hrmax \(low)–\(high)"
        case .none: nil
        }
    }
}
