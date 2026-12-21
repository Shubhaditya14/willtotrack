#if DEBUG
import Foundation
import WillToTrackModels
import WillToTrackStorage

/// Design / screenshot mode: launch with `-demo` (Xcode ▸ scheme ▸ Arguments, or simctl) for an
/// in-memory database and smooth synthetic Health data. Never touches the real database.
/// `-tab strength|cardio|journal|settings` opens that tab.
enum DemoMode {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }

    static var initialTab: AppTab? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-tab"), i + 1 < args.count else { return nil }
        return switch args[i + 1] {
        case "strength": .strength
        case "cardio": .cardio
        case "journal": .journal
        case "settings": .settings
        default: .today
        }
    }

    private static func log<T>(_ what: String, _ body: () async throws -> T) async -> T? {
        do { return try await body() } catch { NSLog("DEMO %@ failed: %@", what, String(describing: error)); return nil }
    }

    /// `-explain hrv|rhr|load|vo2|recovery|…` opens that Explain sheet (screenshots).
    static var explain: ExplainTopic? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-explain"), i + 1 < args.count else { return nil }
        return ExplainTopic(rawValue: args[i + 1])
    }

    /// Routines, a month of workouts (with PRs), journal answers, a cardio plan, profile.
    static func populate(_ app: AppModel) async {
        let db = app.database
        var all: [Exercise] = []
        do {
            for try await list in db.observeExercises() where !list.isEmpty { all = list; break }
        } catch {}
        func ex(_ name: String) -> Exercise? { all.first { $0.name == name } }
        try? await db.setProfileValue("sex", "male")
        try? await db.setProfileValue("birth_date", "1998-04-12")
        try? await db.setBodyweightKg(78)

        let plans: [(String, [(String, Int, Int, Int)])] = [
            ("Push A", [("Barbell Bench Press", 3, 6, 8), ("Barbell Seated Overhead Press", 3, 8, 10), ("Dumbbell Fly", 3, 10, 12)]),
            ("Pull A", [("Barbell Deadlift", 3, 4, 6), ("Barbell Bent Over Row", 3, 8, 10), ("Pull-up", 3, 6, 10)]),
            ("Legs", [("Barbell Squat", 3, 5, 8), ("Barbell Romanian Deadlift", 3, 8, 10), ("Lying Leg Curls", 3, 10, 12)]),
        ]
        var routineIDs: [String] = []
        for (i, (name, items)) in plans.enumerated() {
            let routine = Routine(name: name, restSeconds: 150, position: i)
            let entries = items.enumerated().compactMap { n, item -> RoutineDetail.Entry? in
                guard let e = ex(item.0) else { return nil }
                return .init(item: RoutineItem(routineID: routine.id, exerciseID: e.id, position: n, targetSets: item.1,
                                               repMin: item.2, repMax: item.3), exercise: e)
            }
            if let saved = try? await db.saveRoutine(RoutineDetail(routine: routine, entries: entries)) { routineIDs.append(saved.id) }
        }

        // Four weeks, three lifting days a week, loads creeping up so PRs appear.
        let start: [String: Double] = ["Barbell Bench Press": 70, "Barbell Seated Overhead Press": 42.5, "Dumbbell Fly": 14,
                                       "Barbell Deadlift": 130, "Barbell Bent Over Row": 65, "Pull-up": 0,
                                       "Barbell Squat": 100, "Barbell Romanian Deadlift": 80, "Lying Leg Curls": 40]
        let calendar = Calendar.current
        for week in 0..<4 {
            for (slot, routineIndex) in [(0, 0), (2, 1), (4, 2)] {
                guard routineIndex < routineIDs.count,
                      let day = calendar.date(byAdding: .day, value: -27 + week * 7 + slot, to: calendar.startOfDay(for: .now)),
                      let begin = calendar.date(bySettingHour: 18, minute: 5 * slot, second: 0, of: day), begin < .now,
                      let session = await log("startRoutine", { try await db.startRoutine(id: routineIDs[routineIndex], at: begin) }),
                      let workout = try? await db.workout(sessionID: session.id) else { continue }
                var t = begin.addingTimeInterval(300)
                for entry in workout.entries {
                    let base = start[entry.exercise.name] ?? 20
                    for (n, var set) in entry.sets.enumerated() {
                        set.setType = .working
                        set.weightKg = base + Double(week) * (base >= 60 ? 2.5 : 1)
                        set.reps = (entry.item.targetRepMax ?? 8) - n
                        set.rpe = 7 + Double(n) * 0.5
                        try? await db.updateSet(set)
                        try? await db.startSet(id: set.id, at: t)
                        t = t.addingTimeInterval(45)
                        _ = try? await db.completeSet(id: set.id, at: t)
                        t = t.addingTimeInterval(150)
                    }
                }
                _ = await log("finish", { try await db.finishWorkout(sessionID: session.id, at: t, sessionRPE: 7) })
            }
        }

        // Journal: defaults plus a month of answers.
        try? await db.ensureDefaultJournalItems()
        let items = (try? await db.journalItems()) ?? []
        for back in 1...30 {
            guard let day = JournalDay.adding(-back, to: JournalDay.string(.now)) else { continue }
            for (i, item) in items.enumerated() where item.kind == .bool && (back + i) % 3 != 0 {
                try? await db.setJournalEntry(JournalEntry(date: day, itemID: item.id, valueBool: true, source: .manual))
            }
        }
        try? await db.saveCardioTemplate(CardioTemplate(name: CardioPlan.Preset.norwegian4x4.name,
                                                        plan: CardioPlan.Preset.norwegian4x4.plan))
        try? await db.saveCardioTemplate(CardioTemplate(name: CardioPlan.Preset.zone2.name, plan: CardioPlan.Preset.zone2.plan))
        await app.refreshDailyMetrics(force: true)
        // `-workout`: open a workout in progress (logger screenshots), two sets ticked.
        if ProcessInfo.processInfo.arguments.contains("-workout"), let id = routineIDs.first {
            await app.workout.startRoutine(id)
            if let workout = try? await db.activeWorkout() {
                for set in workout.entries.first?.sets.prefix(2) ?? [] { _ = try? await db.completeSet(id: set.id) }
            }
        }
    }
}

/// Smooth, deterministic synthetic Health data: a slow HRV wave with noise, resting HR moving the
/// opposite way, ~7.4 h sleep, lifting Mon/Wed/Fri and a Saturday run.
struct DemoHealthDataSource: HealthDataSource {
    private let fake = FakeHealthDataSource()
    var isAvailable: Bool { true }

    private static func noise(_ n: Int, _ salt: Int) -> Double {
        var x = UInt64(bitPattern: Int64(n &* 2_654_435_761 &+ salt &* 40_503))
        x ^= x >> 33; x &*= 0xff51afd7ed558ccd; x ^= x >> 33
        return Double(x % 10_000) / 10_000 - 0.5   // −0.5…0.5
    }

    func authorizationRequest() async throws -> HealthAuthorizationRequest { .alreadyRequested }
    func requestReadAuthorization() async throws {}
    func latestRestingHeartRate() async throws -> HealthSample? { try await fake.latestRestingHeartRate() }
    func latestHeartRateVariability() async throws -> HealthSample? { try await fake.latestHeartRateVariability() }
    func latestVO2Max() async throws -> HealthSample? { try await fake.latestVO2Max() }
    func lastNightSleep(now: Date) async throws -> SleepNight? { try await fake.lastNightSleep(now: now) }
    func dayTotals(day: String) async throws -> HealthDayTotals { try await fake.dayTotals(day: day) }
    func latestBodyMassKg() async throws -> Double? { 78 }
    func restingHeartRateMedian(days: Int, endingAt date: Date) async throws -> Double? { 52 }
    func observedHRMax(days: Int, endingAt date: Date) async throws -> Double? { 192 }
    func profile() async -> HealthProfile { HealthProfile(sex: "male", dateOfBirth: DateComponents(year: 1998, month: 4, day: 12)) }
    func workoutDetail(uuid: String) async throws -> HealthWorkoutDetail? { try await fake.workoutDetail(uuid: uuid) }

    func dailyOutcomes(from start: Date, to end: Date) async throws -> [DailyOutcome] {
        guard let first = JournalDay.number(JournalDay.string(start)), let last = JournalDay.number(JournalDay.string(end)) else { return [] }
        return (first...last).map { n in
            let wave = sin(Double(n) * 2 * .pi / 28)
            let hrv = 64 + 7 * wave + 14 * Self.noise(n, 1)
            let rhr = 53 - 1.8 * wave + 3 * Self.noise(n, 2)
            let sleep = 448 + 50 * Self.noise(n, 3) - (n == last ? 35 : 0)
            return DailyOutcome(day: JournalDay.string(number: n), hrvMs: hrv, rhrBpm: rhr, sleepMinutes: sleep,
                                deepSleepMinutes: 75 + 20 * Self.noise(n, 4))
        }
    }

    /// Mon / Wed / Fri 18:00 strength (60 min), Saturday 08:00 run (40 min).
    func workouts(overlapping interval: DateInterval) async throws -> [HealthWorkoutSummary] {
        let calendar = Calendar.current
        var out: [HealthWorkoutSummary] = []
        var day = calendar.startOfDay(for: interval.start)
        while day < interval.end {
            let weekday = calendar.component(.weekday, from: day)
            if [2, 4, 6].contains(weekday), let s = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day) {
                out.append(.init(uuid: "DEMO-S-\(Int(s.timeIntervalSince1970))", start: s, end: s.addingTimeInterval(3600),
                                 activity: "traditional_strength_training", isStrength: true, source: "Apple Watch"))
            }
            if weekday == 7, let s = calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day) {
                out.append(.init(uuid: "DEMO-R-\(Int(s.timeIntervalSince1970))", start: s, end: s.addingTimeInterval(2400),
                                 activity: "running", isStrength: false, source: "Apple Watch"))
            }
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? interval.end
        }
        return out.filter { $0.end > interval.start && $0.start < interval.end }
    }

    func heartRate(from start: Date, to end: Date) async throws -> [HeartRatePoint] {
        stride(from: 0.0, through: end.timeIntervalSince(start), by: 5).map { t in
            let phase = t.truncatingRemainder(dividingBy: 240)
            let effort = phase < 50 ? 55 * phase / 50 : 55 * exp(-(phase - 50) / 45)
            return HeartRatePoint(date: start.addingTimeInterval(t), bpm: 98 + effort + 4 * Self.noise(Int(t), 5))
        }
    }

    func vo2MaxSamples(from start: Date) async throws -> [HealthSample] {
        (0..<16).map { i in
            HealthSample(date: Date().addingTimeInterval(-Double(15 - i) * 10 * 86_400),
                         value: 46.2 + 0.16 * Double(i) + 0.4 * Self.noise(i, 6), unit: "mL/kg/min", source: "Apple Watch")
        }
    }
}
#endif
