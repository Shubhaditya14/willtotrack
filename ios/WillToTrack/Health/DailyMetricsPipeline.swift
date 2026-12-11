import Foundation
import WillToTrackAlgorithms
import WillToTrackModels
import WillToTrackStorage

/// HealthKit → daily_metrics (ALGORITHMS.md §1–§4b). First run backfills 365 days; later runs
/// re-read the last 7 days from Health and recompute the whole series from stored inputs.
/// Also writes widget_snapshot.json for the widgets.
nonisolated struct DailyMetricsPipeline: Sendable {
    struct Progress: Sendable, Equatable {
        var message: String
        var fraction: Double?
    }

    static let backfillDays = 365
    static let refetchDays = 7

    let database: AppDatabase
    let health: any HealthDataSource

    @concurrent
    func run(progress: @escaping @Sendable (Progress) -> Void) async throws -> DailyMetrics? {
        let now = Date()
        guard let todayN = JournalDay.number(JournalDay.string(now)) else { return nil }
        let stored = try await database.allDailyMetrics()
        let storedByDay = Dictionary(stored.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        let fetchStartN = stored.last.flatMap { JournalDay.number($0.date) }.map { min($0, todayN) - Self.refetchDays }
            ?? (todayN - Self.backfillDays)
        let firstN = min(stored.first.flatMap { JournalDay.number($0.date) } ?? fetchStartN, fetchStartN)
        guard let fetchStart = JournalDay.interval(JournalDay.string(number: fetchStartN))?.start else { return nil }

        progress(Progress(message: "Reading sleep, HRV and resting HR…", fraction: nil))
        let outcomes = Dictionary(try await health.dailyOutcomes(from: fetchStart, to: now).map { ($0.day, $0) },
                                  uniquingKeysWith: { a, _ in a })
        func rhr(_ n: Int) -> Double? {
            let day = JournalDay.string(number: n)
            return n >= fetchStartN ? outcomes[day]?.rhrBpm : storedByDay[day]?.rhr
        }

        let loads = try await workoutLoads(from: fetchStart, now: now, rhr: rhr, progress: progress)
        let sessions = try await database.finishedSessions(from: fetchStart, to: now)

        progress(Progress(message: "Computing scores…", fraction: nil))
        let days = Array(firstN...todayN)
        var rhrs: [Double?] = [], lnHRV: [Double?] = [], sleep: [Double?] = [], load: [Double] = [], srpe: [Double?] = []
        for n in days {
            let day = JournalDay.string(number: n)
            if n >= fetchStartN {
                rhrs.append(outcomes[day]?.rhrBpm)
                lnHRV.append(outcomes[day]?.hrvLnMean)
                sleep.append(outcomes[day]?.sleepMinutes)
                load.append(loads.filter { $0.date == day }.reduce(0) { $0 + $1.load })
                let rpe = sessions.filter { JournalDay.string($0.session.startedAt) == day }.compactMap(Self.srpe)
                srpe.append(rpe.isEmpty ? nil : rpe.reduce(0, +))
            } else {
                let old = storedByDay[day]
                rhrs.append(old?.rhr)
                lnHRV.append(old?.hrvLn)
                sleep.append(old?.sleepMinutes)
                load.append(old?.strain ?? 0)
                srpe.append(old?.srpeLoad)
            }
        }
        let series = DailySeries.compute(rhr: rhrs, lnHRV: lnHRV, sleepMinutes: sleep, load: load)
        let version = WillToTrackAlgorithms.algoVersion()
        let rows = days.indices.map { i in
            let d = series[i]
            return DailyMetrics(
                date: JournalDay.string(number: days[i]), rhr: rhrs[i], hrvLn: lnHRV[i], sleepMinutes: sleep[i],
                strain: load[i], srpeLoad: srpe[i], rhrBaseline: d.rhrBaseline, rhrBaselineSD: d.rhrBaselineSD,
                hrvRolling: d.hrvRolling, hrvBaseline: d.hrvBaseline, hrvBaselineSD: d.hrvBaselineSD,
                hrvLower: d.hrvLower, hrvUpper: d.hrvUpper, hrvFlag: d.hrvFlag, sleepBaseline: d.sleepBaseline,
                sleepBaselineSD: d.sleepBaselineSD, fitness: d.fitness, fatigue: d.fatigue, form: d.form,
                recovery: d.recovery.score, recoveryComponents: Self.componentsJSON(d.recovery),
                recoveryCalibrating: d.recoveryCalibrating, strainScore: d.strain.value,
                strainReference: d.strain.reference, strainCalibrating: d.strain.calibratingRemaining,
                sleepNeed: d.sleepNeed.value, sleepScore: d.sleepScore,
                sleepCalibrating: d.sleepNeed.calibratingRemaining, computedAt: now, algoVersion: version)
        }
        try await database.saveDailyMetrics(rows, loads: loads, loadsFrom: JournalDay.string(number: fetchStartN))
        guard let today = rows.last else { return nil }
        try? AppDatabase.writeWidgetSnapshot(WidgetSnapshot(
            date: today.date, generatedAt: now,
            recovery: .init(value: today.recovery, calibratingRemaining: today.recoveryCalibrating),
            strain: .init(value: today.strainScore, calibratingRemaining: today.strainCalibrating),
            sleep: .init(value: today.sleepScore, calibratingRemaining: today.sleepCalibrating),
            status: TodayStatus.line(today)))
        return today
    }

    /// Each workout's load: Banister TRIMP when HR covers ≥ 50% of it; for strength sessions
    /// without usable HR, k · sRPE (§1b) once k is calibrated; otherwise 0, flagged. Two apps
    /// recording one session count once (§11 overlap rule).
    private func workoutLoads(from start: Date, now: Date, rhr: (Int) -> Double?,
                              progress: @Sendable (Progress) -> Void) async throws -> [WorkoutLoad] {
        let version = WillToTrackAlgorithms.algoVersion()
        let workouts = try await health.workouts(overlapping: DateInterval(start: start, end: now))
            .filter { $0.start >= start }
        let sessions = try await database.finishedSessions(from: start.addingTimeInterval(-3600), to: now)
        let factor = DailyScores.srpeTrimpFactor(pairs: try await database.srpeTrimpPairs())
        let hrMax = try await HeartRateProfile.hrMax(database: database, health: health, at: now)?.value
        let sex = try await HeartRateProfile.sex(database: database, health: health)

        // Each app session ↔ the strength workout overlapping it most (≥ 30% of the shorter).
        var sessionFor: [String: WorkoutSession] = [:]
        for (session, _) in sessions {
            guard let end = session.endedAt else { continue }
            let span = DateInterval(start: session.startedAt, end: end)
            if let best = workouts.filter(\.isStrength).max(by: { $0.overlap(with: span) < $1.overlap(with: span) }),
               best.overlap(with: span) >= 0.3 * min(span.duration, best.end.timeIntervalSince(best.start)) {
                sessionFor[best.uuid] = session
            }
        }

        // Pass 1: HR and Banister TRIMP per workout (coverage decides which of two overlapping
        // workouts counts — §11 overlap rule).
        struct Measured {
            var hr: [HeartRatePoint]
            var rest: Double?
            var coverage: Double?
        }
        var measured: [Measured] = []
        for (index, workout) in workouts.enumerated() {
            try Task.checkCancellation()
            progress(Progress(message: "Workout \(index + 1) of \(workouts.count)",
                              fraction: Double(index) / Double(max(workouts.count, 1))))
            let dayN = JournalDay.number(JournalDay.string(workout.start)) ?? 0
            let rests = ((dayN - 6)...dayN).compactMap(rhr).sorted()
            let rest = rests.isEmpty ? nil : JournalStats.percentileLinear(rests, 0.5)
            var m = Measured(hr: [], rest: rest, coverage: nil)
            if let rest, let hrMax, hrMax > rest, sex != nil {
                m.hr = try await health.heartRate(from: workout.start, to: workout.end)
                let minutes = workout.end.timeIntervalSince(workout.start) / 60
                let counted = trimp(m.hr, from: workout.start, rest: rest, hrMax: hrMax, sex: sex!).minutesCounted
                m.coverage = minutes > 0 ? counted / minutes : 0
            }
            measured.append(m)
        }
        let overlaps = CardioMetrics.dedupeOverlaps(workouts.indices.map { i in
            CardioMetrics.OverlapInput(startS: workouts[i].start.timeIntervalSince(start),
                                       endS: workouts[i].end.timeIntervalSince(start), coverage: measured[i].coverage ?? 0)
        })

        // Pass 2: each workout's load.
        var loads: [WorkoutLoad] = []
        for (index, workout) in workouts.enumerated() {
            let day = JournalDay.string(workout.start)
            let m = measured[index], overlap = overlaps[index]
            let session = sessionFor[workout.uuid]
            var load = 0.0, source = WorkoutLoad.Source.none, coverage = m.coverage
            if overlap.duplicate {
                source = .overlap
            } else {
                if let rest = m.rest, let hrMax, let sex, coverage != nil {
                    // Drop HR already counted by an overlapping workout.
                    let hr = m.hr.filter { p in
                        let t = p.date.timeIntervalSince(start)
                        return !overlap.exclude.contains { t >= $0.start && t <= $0.end }
                    }
                    let excluded = overlap.exclude.reduce(0) { $0 + $1.end - $1.start } / 60
                    let minutes = workout.end.timeIntervalSince(workout.start) / 60 - excluded
                    let result = trimp(hr, from: workout.start, rest: rest, hrMax: hrMax, sex: sex)
                    coverage = minutes > 0 ? result.minutesCounted / minutes : 0
                    if (coverage ?? 0) >= 0.5 {
                        load = result.trimp
                        source = .hr
                    }
                }
                if source != .hr, workout.isStrength, let factor, let srpe = session.flatMap(Self.srpe) {
                    load = factor * srpe
                    source = .srpe
                }
            }
            loads.append(WorkoutLoad(id: workout.uuid, date: day, start: workout.start, end: workout.end,
                                     activity: workout.activity, source: source, load: load, hrCoverage: coverage,
                                     sessionID: session?.id, algoVersion: version))
        }
        // App workouts with no Watch workout at all.
        let matched = Set(sessionFor.values.map(\.id))
        for (session, _) in sessions where session.startedAt >= start && !matched.contains(session.id) {
            guard let end = session.endedAt else { continue }
            let srpe = Self.srpe(session)
            let load = factor.flatMap { k in srpe.map { k * $0 } }
            loads.append(WorkoutLoad(id: "session:\(session.id)", date: JournalDay.string(session.startedAt),
                                     start: session.startedAt, end: end, activity: session.name ?? "Strength workout",
                                     source: load == nil ? .none : .srpe, load: load ?? 0, hrCoverage: nil,
                                     sessionID: session.id, algoVersion: version))
        }
        return loads
    }

    private func trimp(_ hr: [HeartRatePoint], from start: Date, rest: Double, hrMax: Double,
                       sex: HeartRateMetrics.Sex) -> HeartRateMetrics.TrimpResult {
        HeartRateMetrics.banisterTrimp(timesS: hr.map { $0.date.timeIntervalSince(start) }, hr: hr.map(\.bpm),
                                       hrRest: rest, hrMax: hrMax, sex: sex)
    }

    /// Foster sRPE: session CR-10 × minutes.
    static func srpe(_ session: WorkoutSession) -> Double? {
        guard let rpe = session.sessionRPE, let end = session.endedAt else { return nil }
        return LoadModel.sessionRPELoad(rpe: rpe, minutes: end.timeIntervalSince(session.startedAt) / 60)
    }

    static func srpe(_ pair: (session: WorkoutSession, metrics: SessionMetricsRow?)) -> Double? {
        srpe(pair.session)
    }

    static func componentsJSON(_ r: Recovery.Result) -> String? {
        guard r.hrv != nil || r.rhr != nil || r.sleep != nil else { return nil }
        let parts = [("hrv", r.hrv), ("rhr", r.rhr), ("sleep", r.sleep)].map { key, value in
            "\"\(key)\":" + (value.map { String($0) } ?? "null")
        }
        return "{" + parts.joined(separator: ",") + "}"
    }
}
