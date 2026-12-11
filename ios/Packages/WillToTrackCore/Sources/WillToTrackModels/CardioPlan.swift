import Foundation

/// A structured cardio workout (cardio_template.structure). The app converts it to a WorkoutKit
/// CustomWorkout when sending it to the Watch; zone and %HRmax targets become bpm ranges then.
public struct CardioPlan: Codable, Hashable, Sendable {
    public enum Activity: String, Codable, CaseIterable, Identifiable, Sendable {
        case running, walking, hiking, cycling, elliptical, rowing, stairClimbing = "stair_climbing", mixedCardio = "mixed_cardio"
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .running: "Run"
            case .walking: "Walk"
            case .hiking: "Hike"
            case .cycling: "Cycle"
            case .elliptical: "Elliptical"
            case .rowing: "Rower"
            case .stairClimbing: "Stair stepper"
            case .mixedCardio: "Mixed cardio"
            }
        }
        public var systemImage: String {
            switch self {
            case .running: "figure.run"
            case .walking: "figure.walk"
            case .hiking: "figure.hiking"
            case .cycling: "figure.outdoor.cycle"
            case .elliptical: "figure.elliptical"
            case .rowing: "figure.rower"
            case .stairClimbing: "figure.stair.stepper"
            case .mixedCardio: "figure.mixed.cardio"
            }
        }
    }

    public enum Location: String, Codable, CaseIterable, Sendable {
        case outdoor, indoor
    }

    public enum Goal: Codable, Hashable, Sendable {
        case open
        case time(seconds: Double)
        case distance(meters: Double)
    }

    public enum Target: Codable, Hashable, Sendable {
        case none
        /// One of my Karvonen zones (1–5), resolved to bpm when sent.
        case zone(Int)
        case heartRate(low: Double, high: Double)
        /// A published %HRmax range (presets), resolved to bpm when sent.
        case percentHRMax(low: Double, high: Double)
        /// Seconds per km; fast ≤ slow.
        case pace(fast: Double, slow: Double)
    }

    public enum StepKind: String, Codable, CaseIterable, Sendable {
        case warmup, work, recovery, cooldown
        public var title: String {
            switch self {
            case .warmup: "Warm-up"
            case .work: "Work"
            case .recovery: "Recovery"
            case .cooldown: "Cool-down"
            }
        }
    }

    public struct Step: Codable, Hashable, Identifiable, Sendable {
        public var id: UUID
        public var kind: StepKind
        public var goal: Goal
        public var target: Target
        public var note: String?

        public init(id: UUID = UUID(), kind: StepKind, goal: Goal, target: Target = .none, note: String? = nil) {
            self.id = id
            self.kind = kind
            self.goal = goal
            self.target = target
            self.note = note
        }
    }

    public struct Block: Codable, Hashable, Identifiable, Sendable {
        public var id: UUID
        public var iterations: Int
        public var steps: [Step]

        public init(id: UUID = UUID(), iterations: Int = 1, steps: [Step]) {
            self.id = id
            self.iterations = iterations
            self.steps = steps
        }
    }

    /// One step in the order the Watch runs it.
    public struct FlatStep: Hashable, Sendable {
        public var step: Step
        /// nil for warm-up / cool-down.
        public var block: Int?
        public var iteration: Int?
    }

    public var activity: Activity
    public var location: Location
    public var warmup: Step?
    public var blocks: [Block]
    public var cooldown: Step?

    public init(activity: Activity, location: Location, warmup: Step? = nil, blocks: [Block], cooldown: Step? = nil) {
        self.activity = activity
        self.location = location
        self.warmup = warmup
        self.blocks = blocks
        self.cooldown = cooldown
    }

    public var flatSteps: [FlatStep] {
        var out: [FlatStep] = []
        if let warmup { out.append(FlatStep(step: warmup, block: nil, iteration: nil)) }
        for (b, block) in blocks.enumerated() {
            for i in 0..<max(block.iterations, 0) {
                out += block.steps.map { FlatStep(step: $0, block: b, iteration: i + 1) }
            }
        }
        if let cooldown { out.append(FlatStep(step: cooldown, block: nil, iteration: nil)) }
        return out
    }

    /// Sum of time goals (distance and open steps are unknown).
    public var plannedSeconds: (seconds: Double, isComplete: Bool) {
        var total = 0.0, complete = true
        for f in flatSteps {
            if case .time(let s) = f.step.goal { total += s } else { complete = false }
        }
        return (total, complete)
    }
}

/// A saved plan (cardio_template row).
public struct CardioTemplate: Codable, Hashable, Identifiable, Sendable {
    /// Also the WorkoutKit plan id, so a finished Apple workout links back here.
    public var id: String
    public var name: String
    public var plan: CardioPlan
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String = UUID().uuidString, name: String, plan: CardioPlan, createdAt: Date = Date(),
                updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.plan = plan
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public enum CodingKeys: String, CodingKey {
        case id, name
        case plan = "structure"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

extension CardioPlan {
    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case zone2, norwegian4x4, sixByOneKm, tempo20
        public var id: String { rawValue }

        public var name: String {
            switch self {
            case .zone2: "Zone 2 — 40 min"
            case .norwegian4x4: "Norwegian 4×4"
            case .sixByOneKm: "6 × 1 km"
            case .tempo20: "Tempo 20 min"
            }
        }

        /// ALGORITHMS.md §11 source.
        public var source: String {
            switch self {
            case .zone2: "40 min in your zone 2 (Karvonen 60–70 % HRR)."
            case .norwegian4x4: "Helgerud et al. 2007: 4 × 4 min at 90–95 % HRmax, 3-min active recovery ≈ 70 % HRmax."
            case .sixByOneKm: "Daniels' Running Formula: VO2max (I) reps at 97–100 % HRmax, jog recoveries."
            case .tempo20: "Daniels' Running Formula: 20-min threshold (T) run at 88–92 % HRmax."
            }
        }

        public var plan: CardioPlan {
            let minute = 60.0
            let warmup = Step(kind: .warmup, goal: .time(seconds: 10 * minute), note: "Easy, ≈ 70 % HRmax")
            let cooldown = Step(kind: .cooldown, goal: .open, note: "Easy until you stop")
            switch self {
            case .zone2:
                return CardioPlan(activity: .running, location: .outdoor,
                                  blocks: [Block(steps: [Step(kind: .work, goal: .time(seconds: 40 * minute), target: .zone(2))])])
            case .norwegian4x4:
                return CardioPlan(activity: .running, location: .outdoor, warmup: warmup, blocks: [Block(iterations: 4, steps: [
                    Step(kind: .work, goal: .time(seconds: 4 * minute), target: .percentHRMax(low: 0.90, high: 0.95)),
                    Step(kind: .recovery, goal: .time(seconds: 3 * minute), note: "Active, ≈ 70 % HRmax"),
                ])], cooldown: cooldown)
            case .sixByOneKm:
                return CardioPlan(activity: .running, location: .outdoor, warmup: warmup, blocks: [Block(iterations: 6, steps: [
                    Step(kind: .work, goal: .distance(meters: 1000), target: .percentHRMax(low: 0.97, high: 1.0)),
                    Step(kind: .recovery, goal: .time(seconds: 3 * minute), note: "Jog"),
                ])], cooldown: cooldown)
            case .tempo20:
                return CardioPlan(activity: .running, location: .outdoor, warmup: warmup, blocks: [Block(steps: [
                    Step(kind: .work, goal: .time(seconds: 20 * minute), target: .percentHRMax(low: 0.88, high: 0.92)),
                ])], cooldown: cooldown)
            }
        }
    }
}

/// My five zones: lower bpm edges of zones 1–5, and HRmax as the top of zone 5.
public struct HeartRateZones: Codable, Equatable, Sendable {
    public var lowerBPM: [Double]
    public var hrMax: Double
    public var hrRest: Double?
    /// "karvonen" (computed) or "custom" (my override).
    public var source: String

    public init(lowerBPM: [Double], hrMax: Double, hrRest: Double?, source: String) {
        self.lowerBPM = lowerBPM
        self.hrMax = hrMax
        self.hrRest = hrRest
        self.source = source
    }

    /// bpm range of zone n (1–5): its lower edge up to the next zone's (HRmax for zone 5).
    public func range(_ zone: Int) -> ClosedRange<Double> {
        let i = min(max(zone, 1), 5) - 1
        return lowerBPM[i]...max(i == 4 ? hrMax : lowerBPM[i + 1], lowerBPM[i])
    }
}
