import Foundation
import HealthKit
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage
import WorkoutKit

/// My zones right now (ALGORITHMS.md §11): override if set, else Karvonen from HRmax/HRrest.
nonisolated enum CardioZones {
    static func current(database: AppDatabase, health: any HealthDataSource, at date: Date = Date()) async -> HeartRateZones? {
        let hrMax = try? await HeartRateProfile.hrMax(database: database, health: health, at: date)?.value
        let hrRest = try? await health.restingHeartRateMedian(days: 7, endingAt: date)
        if let custom = try? await database.zoneOverride() {
            // Without a known HRmax, zone 5 is open-ended above its lower edge.
            return HeartRateZones(lowerBPM: custom, hrMax: max(hrMax ?? 220, custom[4]), hrRest: hrRest ?? nil,
                                  source: "custom")
        }
        guard let hrMax, let rest = hrRest ?? nil, hrMax > rest else { return nil }
        return HeartRateZones(lowerBPM: CardioMetrics.hrZones(hrRest: rest, hrMax: hrMax), hrMax: hrMax,
                              hrRest: rest, source: "karvonen")
    }
}

/// CardioPlan ⇄ WorkoutKit. Zone and %HRmax targets become bpm ranges here, so the Watch alerts
/// on my zones; the ranges are frozen into the plan when it is sent.
nonisolated enum CardioWorkoutKit {
    static func activityType(_ a: CardioPlan.Activity) -> HKWorkoutActivityType {
        switch a {
        case .running: .running
        case .walking: .walking
        case .hiking: .hiking
        case .cycling: .cycling
        case .elliptical: .elliptical
        case .rowing: .rowing
        case .stairClimbing: .stairClimbing
        case .mixedCardio: .mixedCardio
        }
    }

    static func location(_ l: CardioPlan.Location) -> HKWorkoutSessionLocationType {
        l == .indoor ? .indoor : .outdoor
    }

    /// Activities Apple's Workout app accepts as custom workouts.
    static var supportedActivities: [CardioPlan.Activity] {
        CardioPlan.Activity.allCases.filter { CustomWorkout.supportsActivity(activityType($0)) }
    }

    /// bpm range of a heart-rate target (nil for pace/none, or when zones are unknown).
    static func bpmRange(_ target: CardioPlan.Target, zones: HeartRateZones?) -> ClosedRange<Double>? {
        switch target {
        case .zone(let n): return zones.map { r in let x = r.range(n); return x.lowerBound.rounded()...x.upperBound.rounded() }
        case .heartRate(let low, let high): return low...max(high, low)
        case .percentHRMax(let low, let high):
            guard let max = zones?.hrMax else { return nil }
            return (low * max).rounded()...(high * max).rounded()
        case .none, .pace: return nil
        }
    }

    static func goal(_ g: CardioPlan.Goal) -> WorkoutGoal {
        switch g {
        case .open: .open
        case .time(let s): .time(s, .seconds)
        case .distance(let m): .distance(m, .meters)
        }
    }

    static func alert(_ t: CardioPlan.Target, zones: HeartRateZones?) -> (any WorkoutAlert)? {
        if case .pace(let fast, let slow) = t, fast > 0, slow >= fast {
            return SpeedRangeAlert.speed((1000 / slow)...(1000 / fast), unit: .metersPerSecond, metric: .current)
        }
        return bpmRange(t, zones: zones).map { HeartRateRangeAlert.heartRate($0) }
    }

    /// Problems Apple's checks (or missing zones) would reject; empty = ready to send.
    static func problems(_ plan: CardioPlan, zones: HeartRateZones?) -> [String] {
        let activity = activityType(plan.activity), place = location(plan.location)
        guard CustomWorkout.supportsActivity(activity) else {
            return ["Apple's Workout app doesn't support custom \(plan.activity.title.lowercased()) workouts."]
        }
        var out: [String] = []
        if plan.blocks.isEmpty || plan.blocks.allSatisfy({ $0.steps.isEmpty }) { out.append("Add at least one interval step.") }
        for (n, f) in plan.flatSteps.enumerated() {
            let label = "Step \(n + 1) (\(f.step.kind.title))"
            if !CustomWorkout.supportsGoal(goal(f.step.goal), activity: activity, location: place) {
                out.append("\(label): this goal isn't supported for \(plan.activity.title) \(plan.location.rawValue).")
            }
            if f.step.target != .none {
                if let a = alert(f.step.target, zones: zones) {
                    if !CustomWorkout.supportsAlert(a, activity: activity, location: place) {
                        out.append("\(label): this target isn't supported for \(plan.activity.title) \(plan.location.rawValue).")
                    }
                } else {
                    out.append("\(label): needs your HRmax and resting HR to turn the target into bpm.")
                }
            }
            if case .time(let s) = f.step.goal, s <= 0 { out.append("\(label): time must be more than 0.") }
            if case .distance(let m) = f.step.goal, m <= 0 { out.append("\(label): distance must be more than 0.") }
        }
        // Problems are listed once each even if a block repeats.
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    static func step(_ s: CardioPlan.Step, zones: HeartRateZones?) -> WorkoutStep {
        WorkoutStep(goal: goal(s.goal), alert: alert(s.target, zones: zones), displayName: s.note)
    }

    /// The plan the Watch runs. Its id is the template id, so the finished workout links back.
    static func workoutPlan(_ template: CardioTemplate, zones: HeartRateZones?) -> WorkoutPlan {
        let p = template.plan
        let blocks = p.blocks.map { block in
            IntervalBlock(steps: block.steps.map { s in
                IntervalStep(s.kind == .recovery ? .recovery : .work, step: step(s, zones: zones))
            }, iterations: max(block.iterations, 1))
        }
        let custom = CustomWorkout(activity: activityType(p.activity), location: location(p.location),
                                   displayName: template.name, warmup: p.warmup.map { step($0, zones: zones) },
                                   blocks: blocks, cooldown: p.cooldown.map { step($0, zones: zones) })
        return WorkoutPlan(.custom(custom), id: UUID(uuidString: template.id) ?? UUID())
    }

    /// The plan a finished workout actually ran, back as a CardioPlan (targets as bpm/pace).
    static func cardioPlan(from plan: WorkoutPlan) -> (name: String?, plan: CardioPlan)? {
        guard case .custom(let w) = plan.workout else { return nil }
        func goal(_ g: WorkoutGoal) -> CardioPlan.Goal {
            switch g {
            case .time(let v, let unit): .time(seconds: Measurement(value: v, unit: unit).converted(to: .seconds).value)
            case .distance(let v, let unit): .distance(meters: Measurement(value: v, unit: unit).converted(to: .meters).value)
            default: .open
            }
        }
        func target(_ a: (any WorkoutAlert)?) -> CardioPlan.Target {
            if let hr = a as? HeartRateRangeAlert {
                let unit = UnitFrequency.countPerMinute
                return .heartRate(low: hr.target.lowerBound.converted(to: unit).value,
                                  high: hr.target.upperBound.converted(to: unit).value)
            }
            if let speed = a as? SpeedRangeAlert {
                let low = speed.target.lowerBound.converted(to: .metersPerSecond).value
                let high = speed.target.upperBound.converted(to: .metersPerSecond).value
                guard low > 0, high > 0 else { return .none }
                return .pace(fast: 1000 / high, slow: 1000 / low)
            }
            return .none
        }
        func step(_ s: WorkoutStep, _ kind: CardioPlan.StepKind) -> CardioPlan.Step {
            CardioPlan.Step(kind: kind, goal: goal(s.goal), target: target(s.alert), note: s.displayName)
        }
        let activity = CardioPlan.Activity.allCases.first { activityType($0) == w.activity } ?? .mixedCardio
        let plan = CardioPlan(
            activity: activity, location: w.location == .indoor ? .indoor : .outdoor,
            warmup: w.warmup.map { step($0, .warmup) },
            blocks: w.blocks.map { b in
                CardioPlan.Block(iterations: b.iterations,
                                 steps: b.steps.map { step($0.step, $0.purpose == .recovery ? .recovery : .work) })
            },
            cooldown: w.cooldown.map { step($0, .cooldown) })
        return (w.displayName, plan)
    }
}

extension UnitFrequency {
    /// Beats per minute.
    nonisolated static var countPerMinute: UnitFrequency { WorkoutAlertMetric.countPerMinute }
}

/// WorkoutKit's scheduling permission. Its state type isn't Sendable, so it's read off the main
/// actor and returned as this plain value.
nonisolated enum SchedulerAccess: Sendable {
    case authorized, notDetermined, denied

    @concurrent
    static func current(requestIfNeeded: Bool) async -> SchedulerAccess {
        let scheduler = WorkoutScheduler.shared
        var state = await scheduler.authorizationState
        if state == .notDetermined && requestIfNeeded { state = await scheduler.requestAuthorization() }
        switch state {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }
}
