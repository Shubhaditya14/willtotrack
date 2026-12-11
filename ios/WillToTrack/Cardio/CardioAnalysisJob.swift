import Foundation
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// One Apple Health cardio workout → cardio_session / cardio_step / cardio_split (ALGORITHMS.md
/// §11). Display-only: daily strain comes from workout_load, so nothing here adds load.
nonisolated struct CardioAnalysisJob: Sendable {
    let database: AppDatabase
    let health: any HealthDataSource

    /// Workouts analysed with an older algorithm version are redone.
    @concurrent
    func analyzeMissing(_ workouts: [HealthWorkoutSummary]) async {
        let version = WillToTrackAlgorithms.algoVersion()
        for w in workouts {
            if let stored = try? await database.cardioAnalysis(id: w.uuid), stored.session.algoVersion == version { continue }
            _ = try? await analyze(uuid: w.uuid)
        }
    }

    @concurrent
    func analyze(uuid: String) async throws -> CardioAnalysis? {
        guard let detail = try await health.workoutDetail(uuid: uuid) else { return nil }
        let start = detail.summary.start, end = detail.summary.end
        let duration = end.timeIntervalSince(start)
        let pauses = detail.pauses.map { CardioMetrics.Span(start: $0.start.timeIntervalSince(start), end: $0.end.timeIntervalSince(start)) }
        let paused = pauses.reduce(0) { $0 + max(0, min($1.end, duration) - max($1.start, 0)) }
        let distance = detail.distance.map {
            CardioMetrics.DistanceSample(start: $0.start.timeIntervalSince(start), end: $0.end.timeIntervalSince(start), meters: $0.meters)
        }

        // HR through 3 min after the end (for the HRR60 fallback).
        let allHR = try await health.heartRate(from: start, to: end.addingTimeInterval(180))
        let allT = allHR.map { $0.date.timeIntervalSince(start) }, allBPM = allHR.map(\.bpm)
        let inside = allHR.indices.filter { allT[$0] <= duration }
        let t = inside.map { allT[$0] }, hr = inside.map { allBPM[$0] }

        let zones = await CardioZones.current(database: database, health: health, at: start)
        let hrMax = try await HeartRateProfile.hrMax(database: database, health: health, at: start)?.value
        let sex = try await HeartRateProfile.sex(database: database, health: health)
        let hrRest = try await health.restingHeartRateMedian(days: 7, endingAt: start)

        let intervals = HeartRateMetrics.intervals(timesS: t, hr: hr, maxGapSeconds: HeartRateMetrics.defaultMaxGapSeconds)
        let hrSeconds = intervals.reduce(0) { $0 + $1.0 }
        let avg = hrSeconds > 0 ? intervals.reduce(0) { $0 + $1.0 * $1.1 } / hrSeconds : nil
        var banister: Double?, edwards: Double?
        if let hrMax, let hrRest, let sex, hrMax > hrRest {
            banister = HeartRateMetrics.banisterTrimp(timesS: t, hr: hr, hrRest: hrRest, hrMax: hrMax, sex: sex).trimp
        }
        if let hrMax { edwards = HeartRateMetrics.edwardsTrimp(timesS: t, hr: hr, hrMax: hrMax).trimp }
        let zoneSeconds = zones.map { CardioMetrics.timeInZones(timesS: t, hr: hr, lowerBPM: $0.lowerBPM) }

        var hrr60 = detail.appleHRR60, hrr60Source: String? = hrr60 == nil ? nil : "apple"
        if hrr60 == nil, let value = HeartRateMetrics.hrr60(timesS: allT, hr: allBPM, windowStartS: duration - 120,
                                                           windowEndS: duration + 180) {
            hrr60 = value
            hrr60Source = "samples"
        }

        // Interval steps, rebuilt from the plan the Watch ran.
        var steps: [CardioStepResult] = []
        if let plan = detail.plan {
            let flat = plan.flatSteps
            let windows = CardioMetrics.stepWindows(goals: flat.map { Self.goal($0.step.goal) }, durationS: duration,
                                                    pauses: pauses, distance: distance)
            for (i, f) in flat.enumerated() {
                var row = CardioStepResult(sessionID: uuid, position: i, kind: f.step.kind.rawValue, block: f.block,
                                           iteration: f.iteration, goal: CardioFormat.storedGoal(f.step.goal),
                                           target: CardioFormat.storedTarget(f.step.target),
                                           startS: windows[i]?.start, endS: windows[i]?.end)
                if let w = windows[i] {
                    var low = 0.0, high = 400.0, hasHRTarget = false
                    if case .heartRate(let l, let h) = f.step.target { (low, high, hasHRTarget) = (l, h, true) }
                    let r = CardioMetrics.hrTargetResult(timesS: t, hr: hr, startS: w.start, endS: w.end, low: low, high: high)
                    row.meanHR = r.meanHR
                    if hasHRTarget {
                        (row.inFraction, row.belowFraction, row.aboveFraction, row.hit) = (r.inFraction, r.belowFraction, r.aboveFraction, r.hit)
                    }
                    if !distance.isEmpty {
                        var fast = 0.0, slow = 1e9, hasPace = false
                        if case .pace(let f, let s) = f.step.target { (fast, slow, hasPace) = (f, s, true) }
                        let p = CardioMetrics.paceTargetResult(distance: distance, pauses: pauses, startS: w.start, endS: w.end,
                                                               fastSPerKm: fast, slowSPerKm: slow)
                        row.distanceM = p.distanceM
                        row.paceSPerKm = p.paceSPerKm
                        if hasPace { row.hit = p.hit }
                    }
                }
                steps.append(row)
            }
        }

        var templateID: String?
        if let id = detail.planID { templateID = await template(id) }
        let session = CardioSession(
            id: uuid, templateID: templateID, planName: detail.planName, start: start, end: end,
            activity: detail.summary.activity, durationS: duration - paused,
            distanceM: detail.totalDistanceM ?? (distance.isEmpty ? nil : distance.reduce(0) { $0 + $1.meters }),
            avgHR: avg, maxHR: hr.max(), hrRestBPM: hrRest, hrMaxBPM: zones?.hrMax ?? hrMax, zoneSource: zones?.source,
            zoneLowerBPM: zones?.lowerBPM, zoneSeconds: zoneSeconds ?? Array(repeating: 0, count: 6),
            banisterTrimp: banister, edwardsTrimp: edwards, hrCoverage: duration > 0 ? hrSeconds / duration : nil,
            hrr60: hrr60, hrr60Source: hrr60Source, alignment: detail.plan == nil ? "none" : "plan",
            algoVersion: WillToTrackAlgorithms.algoVersion())
        let splits = CardioMetrics.splits(distance: distance, pauses: pauses).map {
            CardioSplit(sessionID: uuid, position: $0.index, distanceM: $0.distanceM, seconds: $0.seconds)
        }
        let analysis = CardioAnalysis(session: session, steps: steps, splits: splits)
        try await database.saveCardioAnalysis(analysis)
        return analysis
    }

    /// The template id if this plan came from one of my templates (it may have been deleted).
    private func template(_ id: String) async -> String? {
        (try? await database.cardioTemplate(id: id))?.id
    }

    static func goal(_ g: CardioPlan.Goal) -> CardioMetrics.Goal {
        switch g {
        case .open: .open
        case .time(let s): .time(s)
        case .distance(let m): .distance(m)
        }
    }
}
