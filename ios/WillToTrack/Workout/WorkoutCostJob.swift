import Foundation
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// Computes a finished workout's per-set cardio cost (ALGORITHMS.md §6) and session loads
/// (HR-TRIMP §1, sRPE §5) and stores them. Runs off the main thread.
nonisolated struct WorkoutCostJob: Sendable {
    enum Outcome: Equatable, Sendable {
        case computed
        /// No overlapping Apple strength workout — sRPE is still stored.
        case noWatchWorkout
        case missing(String)
        case notFinished
    }

    let database: AppDatabase
    let health: any HealthDataSource
    let sessionID: String

    @concurrent
    func run() async throws -> Outcome {
        guard let workout = try await database.workout(sessionID: sessionID),
              let end = workout.session.endedAt else { return .notFinished }
        let start = workout.session.startedAt
        let minutes = end.timeIntervalSince(start) / 60
        let srpe = workout.session.sessionRPE.map { $0 * minutes }        // Foster: CR-10 × minutes
        let version = WillToTrackAlgorithms.algoVersion()

        // Match the Apple strength workout that overlaps this session the most.
        let session = DateInterval(start: start, end: end)
        let candidates = try await health.workouts(overlapping: DateInterval(start: start.addingTimeInterval(-600),
                                                                             end: end.addingTimeInterval(600)))
            .filter(\.isStrength)
        // Exact first: the workout our Watch app saved for this session (its UUID or our id in the
        // workout's metadata); otherwise the strength workout overlapping it most.
        let exact = candidates.first { $0.uuid == workout.session.hkWorkoutUUID || $0.externalID == sessionID }
        let overlapping = candidates.max(by: { $0.overlap(with: session) < $1.overlap(with: session) })
            .flatMap { $0.overlap(with: session) >= 0.3 * min(session.duration, $0.end.timeIntervalSince($0.start)) ? $0 : nil }
        guard let matched = exact ?? overlapping else {
            try await saveSessionOnly(srpe: srpe, version: version)
            return .noWatchWorkout
        }

        guard let (hrMax, hrMaxSource) = try await HeartRateProfile.hrMax(database: database, health: health, at: start) else {
            return .missing("Add your date of birth in Settings ▸ Profile (needed for HRmax until the Watch has seen a hard effort).")
        }
        guard let hrRest = try await health.restingHeartRateMedian(days: 7, endingAt: start), hrMax > hrRest else {
            return .missing("No resting heart rate from your Watch in the week before this workout.")
        }
        let sex = try await HeartRateProfile.sex(database: database, health: health)?.rawValue

        let samples = try await health.heartRate(from: matched.start.addingTimeInterval(-60),
                                                 to: max(matched.end, end).addingTimeInterval(180))
        let origin = samples.first?.date ?? matched.start
        let times = samples.map { $0.date.timeIntervalSince(origin) }, bpm = samples.map(\.bpm)

        let completed = workout.entries.flatMap(\.sets).filter(\.isCompleted)
            .sorted { ($0.endedAt ?? .distantPast) < ($1.endedAt ?? .distantPast) }
        let inputs = completed.map { set in
            SetCost.SetInput(startS: set.startedAt.map { $0.timeIntervalSince(origin) },
                             endS: (set.endedAt ?? origin).timeIntervalSince(origin),
                             key: "\(set.exerciseID)|\(set.weightKg ?? 0)|\(set.reps ?? 0)|\(set.durationSeconds ?? 0)")
        }
        let results = SetCost.compute(sets: inputs, timesS: times, hr: bpm, hrRest: hrRest, hrMax: hrMax)

        let inWorkout = samples.filter { $0.date >= matched.start && $0.date <= matched.end }
        let trimp = sex.flatMap(HeartRateMetrics.Sex.init(rawValue:)).map {
            HeartRateMetrics.banisterTrimp(timesS: inWorkout.map { $0.date.timeIntervalSince(origin) },
                                           hr: inWorkout.map(\.bpm), hrRest: hrRest, hrMax: hrMax, sex: $0)
        }
        let workoutMinutes = matched.end.timeIntervalSince(matched.start) / 60
        let now = Date()
        try await database.saveWorkoutMetrics(
            SessionMetricsRow(sessionID: sessionID, hkWorkoutUUID: matched.uuid, hrTrimp: trimp?.trimp,
                              hrMinutes: trimp?.minutesCounted,
                              hrCoverage: trimp.map { workoutMinutes > 0 ? $0.minutesCounted / workoutMinutes : 0 },
                              srpeLoad: srpe, hrRestBPM: hrRest, hrMaxBPM: hrMax, hrMaxSource: hrMaxSource,
                              sex: sex, computedAt: now, algoVersion: version),
            sets: zip(completed, results).map { set, r in
                SetMetricsRow(setID: set.id, hrRise: r.riseBPM, hrCost: r.costHRRMin, hrr60: r.hrr60BPM,
                              drift: r.drift, baselineBPM: r.baselineBPM, peakBPM: r.peakBPM,
                              samples: r.samples, quality: r.quality?.rawValue, computedAt: now, algoVersion: version)
            })
        return .computed
    }

    private func saveSessionOnly(srpe: Double?, version: Int) async throws {
        try await database.saveWorkoutMetrics(
            SessionMetricsRow(sessionID: sessionID, hkWorkoutUUID: nil, hrTrimp: nil, hrMinutes: nil,
                              hrCoverage: nil, srpeLoad: srpe, hrRestBPM: nil, hrMaxBPM: nil, hrMaxSource: nil,
                              sex: nil, computedAt: Date(), algoVersion: version),
            sets: [])
    }
}
