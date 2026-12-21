import Foundation

/// Trophies (ALGORITHMS.md §9c [OUR DESIGN]): simple milestones counted from my own workouts.
/// Motivational, not science — no strength standard is implied by the bodyweight ratios.
public enum Milestones {
    public enum Kind: String, Codable, Sendable {
        case firstWorkout = "first_workout", sessions, streak, volume, bodyweight
    }

    public enum Lift: String, CaseIterable, Sendable {
        case bench, squat, deadlift, overheadPress = "overhead_press"

        public var title: String {
            switch self {
            case .bench: "Bench press"
            case .squat: "Squat"
            case .deadlift: "Deadlift"
            case .overheadPress: "Overhead press"
            }
        }

        /// Library exercises that count (barbell competition-style lifts only).
        public static let names: [Lift: Set<String>] = [
            .bench: ["barbell bench press", "barbell bench press - medium grip", "bench press - powerlifting",
                     "paused bench press", "wide-grip barbell bench press", "barbell wide bench press"],
            .squat: ["barbell squat", "barbell full squat", "barbell full squat (back pov)", "barbell full squat (side pov)",
                     "barbell high bar squat", "barbell low bar squat"],
            .deadlift: ["barbell deadlift", "barbell sumo deadlift"],
            .overheadPress: ["standing military press", "barbell shoulder press"],
        ]

        public static func matching(exerciseName: String) -> Lift? {
            let n = exerciseName.lowercased()
            return allCases.first { names[$0]?.contains(n) == true }
        }
    }

    public static let sessionCounts = [10, 50, 100, 250, 500]
    public static let streakWeeks = [4, 8, 12, 26, 52]
    public static let volumeKg: [Double] = [10_000, 50_000, 100_000, 250_000, 500_000, 1_000_000]
    public static let ratios: [(Lift, Double)] = [(.bench, 1), (.bench, 1.25), (.bench, 1.5), (.squat, 1.5), (.squat, 2),
                                                  (.deadlift, 2), (.deadlift, 2.5), (.overheadPress, 0.75), (.overheadPress, 1)]

    public struct Definition: Equatable, Sendable, Identifiable {
        public var id: String
        public var kind: Kind
        public var title: String
        public var detail: String
        /// Sessions, weeks, kg or × bodyweight.
        public var target: Double
        public var lift: Lift?
    }

    public struct Award: Equatable, Sendable {
        public var id: String
        public var kind: Kind
        public var title: String
        public var detail: String
        public var value: Double
        public var achievedAt: Date
        public var sessionID: String?
    }

    /// A finished workout: its start and Σ kg × reps of working sets with weight.
    public struct SessionInput: Sendable {
        public var id: String
        public var start: Date
        public var volumeKg: Double
        public init(id: String, start: Date, volumeKg: Double) {
            self.id = id
            self.start = start
            self.volumeKg = volumeKg
        }
    }

    /// A completed working set of one of the four lifts.
    public struct LiftInput: Sendable {
        public var lift: Lift
        public var weightKg: Double
        public var date: Date
        public var sessionID: String
        public init(lift: Lift, weightKg: Double, date: Date, sessionID: String) {
            self.lift = lift
            self.weightKg = weightKg
            self.date = date
            self.sessionID = sessionID
        }
    }

    private static func tonnes(_ kg: Double) -> String {
        kg >= 1000 ? "\((kg / 1000).formatted(.number.precision(.fractionLength(0)))) t" : "\(Int(kg)) kg"
    }

    private static func ratio(_ r: Double) -> String { "\(r.formatted(.number.precision(.fractionLength(0...2))))×" }

    public static func catalog(includeBodyweight: Bool) -> [Definition] {
        var out = [Definition(id: "first_workout", kind: .firstWorkout, title: "First workout", detail: "Finish a workout", target: 1)]
        out += sessionCounts.map { Definition(id: "sessions_\($0)", kind: .sessions, title: "\($0) workouts", detail: "Finish \($0) workouts", target: Double($0)) }
        out += streakWeeks.map { Definition(id: "streak_\($0)", kind: .streak, title: "\($0)-week streak", detail: "Train every week for \($0) weeks in a row", target: Double($0)) }
        out += volumeKg.map { Definition(id: "volume_\(Int($0))", kind: .volume, title: "\(tonnes($0)) lifted", detail: "Lifetime volume (kg × reps of working sets)", target: $0) }
        if includeBodyweight {
            out += ratios.map { lift, r in
                Definition(id: "bw_\(lift.rawValue)_\(r)", kind: .bodyweight, title: "\(ratio(r)) bodyweight \(lift.title.lowercased())",
                           detail: "Lift \(ratio(r)) your bodyweight for at least one rep", target: r, lift: lift)
            }
        }
        return out
    }

    /// Monday-start week of a date.
    static func week(_ date: Date, _ calendar: Calendar) -> Date {
        var c = calendar
        c.firstWeekday = 2
        return c.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }

    /// Every milestone reached, dated by the workout (or set) that reached it.
    public static func compute(sessions: [SessionInput], lifts: [LiftInput], bodyweightKg: Double?,
                               calendar: Calendar = .current) -> [Award] {
        let defs = Dictionary(uniqueKeysWithValues: catalog(includeBodyweight: true).map { ($0.id, $0) })
        func award(_ id: String, value: Double, at date: Date, session: String?) -> Award {
            let d = defs[id]!
            return Award(id: id, kind: d.kind, title: d.title, detail: d.detail, value: value, achievedAt: date, sessionID: session)
        }
        var out: [Award] = []
        let ordered = sessions.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        var volume = 0.0, run = 0, lastWeek: Date?, streakDone = Set<Int>(), volumeDone = Set<Double>()
        for (i, s) in ordered.enumerated() {
            let n = i + 1
            if n == 1 { out.append(award("first_workout", value: 1, at: s.start, session: s.id)) }
            if sessionCounts.contains(n) { out.append(award("sessions_\(n)", value: Double(n), at: s.start, session: s.id)) }
            let w = week(s.start, calendar)
            if w != lastWeek {
                let gap = lastWeek.flatMap { calendar.dateComponents([.day], from: $0, to: w).day }
                run = gap.map { $0 <= 7 ? run + 1 : 1 } ?? 1
                lastWeek = w
                for target in streakWeeks where run >= target && !streakDone.contains(target) {
                    streakDone.insert(target)
                    out.append(award("streak_\(target)", value: Double(target), at: s.start, session: s.id))
                }
            }
            volume += s.volumeKg
            for target in volumeKg where volume >= target && !volumeDone.contains(target) {
                volumeDone.insert(target)
                out.append(award("volume_\(Int(target))", value: volume, at: s.start, session: s.id))
            }
        }
        if let bw = bodyweightKg, bw > 0 {
            for (lift, r) in ratios {
                if let first = lifts.filter({ $0.lift == lift && $0.weightKg >= r * bw - 1e-9 })
                    .min(by: { ($0.date, $0.sessionID) < ($1.date, $1.sessionID) }) {
                    out.append(award("bw_\(lift.rawValue)_\(r)", value: first.weightKg / bw, at: first.date, session: first.sessionID))
                }
            }
        }
        return out
    }

    /// Where I stand on each kind, for the locked trophies: workouts, current weekly streak,
    /// lifetime kg, best ratio per lift.
    public static func progress(sessions: [SessionInput], lifts: [LiftInput], bodyweightKg: Double?, now: Date,
                                calendar: Calendar = .current) -> [String: Double] {
        var out: [String: Double] = ["sessions": Double(sessions.count), "volume": sessions.reduce(0) { $0 + $1.volumeKg }]
        let weeks = Set(sessions.map { week($0.start, calendar) })
        var run = 0.0, w = week(now, calendar)
        if !weeks.contains(w) { w = calendar.date(byAdding: .day, value: -7, to: w) ?? w }   // this week not trained yet
        while weeks.contains(w) {
            run += 1
            w = calendar.date(byAdding: .day, value: -7, to: w) ?? w
        }
        out["streak"] = run
        if let bw = bodyweightKg, bw > 0 {
            for lift in Lift.allCases {
                out["bw_\(lift.rawValue)"] = (lifts.filter { $0.lift == lift }.map(\.weightKg).max() ?? 0) / bw
            }
        }
        return out
    }
}
