import Foundation
import Testing
@testable import WillToTrackAlgorithms

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let day = 86_400.0

/// Session `s` (day index) with sets (kg, reps, warm-up?).
private func session(_ s: Int, _ sets: [(Double, Int, Bool)]) -> [PersonalRecords.SetInput] {
    sets.enumerated().map { i, x in
        PersonalRecords.SetInput(id: "s\(s)-\(i)", sessionID: "S\(s)", sessionStart: t0.addingTimeInterval(Double(s) * day),
                                 endedAt: t0.addingTimeInterval(Double(s) * day + Double(i + 1) * 120),
                                 isWarmup: x.2, weightKg: x.0, reps: x.1, durationSeconds: nil)
    }
}

private func kinds(_ r: [PersonalRecords.Record], in session: String) -> [PersonalRecords.Kind] {
    r.filter { $0.sessionID == session }.map(\.kind)
}

@Test func e1rmMatchesPython() throws {
    for c in try Fixture.cases("strength", "e1rm_epley") {
        let i = try #require(c["input"] as? [String: Any])
        let got = StrengthMetrics.e1RMEpley(weight: try #require(Fixture.double(i["weight"])), reps: i["reps"] as? Int ?? 0)
        #expect(Fixture.close(got, c["expected"]), "\(c["name"] ?? "")")
    }
    for c in try Fixture.cases("strength", "e1rm_brzycki") {
        let i = try #require(c["input"] as? [String: Any])
        let got = StrengthMetrics.e1RMBrzycki(weight: try #require(Fixture.double(i["weight"])), reps: i["reps"] as? Int ?? 0)
        #expect(Fixture.close(got, c["expected"]), "\(c["name"] ?? "")")
    }
}

@Test func firstSessionIsABaselineAndWarmupsNeverCount() {
    // Session 0: first time — a heavier second set is not a PR.
    let sets = session(0, [(60, 8, false), (70, 5, false)])
        // Session 1: a 100 kg warm-up single (never counts), then 72.5 × 5.
        + session(1, [(100, 1, true), (72.5, 5, false)])
    let r = PersonalRecords.detect(sets, tracking: .weightReps)
    #expect(kinds(r, in: "S0").isEmpty)
    let heaviest = r.first { $0.kind == .heaviestWeight }
    #expect(heaviest?.value == 72.5 && heaviest?.previous == 70 && heaviest?.setID == "s1-1")
}

@Test func eachWeightRepsKindIsDetectedOncePerSession() {
    let sets = session(0, [(60, 8, false), (60, 8, false)])               // baseline: 960 kg session
        + session(1, [(60, 10, false), (65, 6, false), (65, 6, false)])    // reps at 60 ↑, heaviest, e1RM, volume
        + session(2, [(60, 10, false)])                                    // tie → nothing
    let r = PersonalRecords.detect(sets, tracking: .weightReps)
    let s1 = Set(kinds(r, in: "S1"))
    #expect(s1 == [.heaviestWeight, .e1rm, .repsAtWeight, .setVolume, .sessionVolume])
    #expect(r.filter { $0.sessionID == "S1" && $0.kind == .heaviestWeight }.count == 1)   // one per kind
    let reps = r.first { $0.kind == .repsAtWeight }
    #expect(reps?.weightKg == 60 && reps?.value == 10 && reps?.previous == 8)            // 65 kg: first time → baseline
    let e1rm = r.first { $0.kind == .e1rm }
    #expect(abs((e1rm?.value ?? 0) - 60 * (1 + 10.0 / 30)) < 1e-9)                       // 60 × 10 beats 65 × 6
    let session = r.first { $0.kind == .sessionVolume }
    #expect(session?.value == 600 + 390 + 390 && session?.previous == 960 && session?.setID == "s1-2")
    #expect(kinds(r, in: "S2").isEmpty)
}

@Test func holdsAndAssistedExercises() {
    func hold(_ s: Int, _ seconds: [Double]) -> [PersonalRecords.SetInput] {
        seconds.enumerated().map { i, d in
            .init(id: "h\(s)-\(i)", sessionID: "H\(s)", sessionStart: t0.addingTimeInterval(Double(s) * day),
                  endedAt: t0.addingTimeInterval(Double(s) * day + Double(i) * 60), isWarmup: false,
                  weightKg: nil, reps: nil, durationSeconds: d)
        }
    }
    let holds = PersonalRecords.detect(hold(0, [45, 50]) + hold(1, [60]), tracking: .duration)
    #expect(holds.map(\.kind) == [.longestHold] && holds.first?.value == 60 && holds.first?.previous == 50)
    // Assisted pull-up: −30 kg → −20 kg is "heavier" (less help); no volume/e1RM.
    let assisted = PersonalRecords.detect(session(0, [(-30, 8, false)]) + session(1, [(-20, 6, false)]), tracking: .assisted)
    #expect(assisted.map(\.kind) == [.heaviestWeight] && assisted.first?.value == -20)
}

@Test func bestsTableAndEditingHistory() {
    var sets = session(0, [(60, 8, false)]) + session(1, [(70, 5, false)]) + session(2, [(75, 3, false)])
    #expect(PersonalRecords.detect(sets, tracking: .weightReps).filter { $0.kind == .heaviestWeight }.map(\.sessionID) == ["S1", "S2"])
    // Edit session 1 to 80 kg: it now holds the record and session 2's 75 is no longer a PR.
    sets[1].weightKg = 80
    let after = PersonalRecords.detect(sets, tracking: .weightReps).filter { $0.kind == .heaviestWeight }
    #expect(after.map(\.sessionID) == ["S1"] && after.first?.value == 80)
    let best = PersonalRecords.bests(sets, tracking: .weightReps).first { $0.kind == .heaviestWeight }
    #expect(best?.value == 80 && best?.sessionID == "S1")
}

@Test func milestonesFromMyWorkouts() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    // 12 workouts, one a week for 12 weeks, 1 000 kg each.
    let sessions = (0..<12).map { Milestones.SessionInput(id: "S\($0)", start: t0.addingTimeInterval(Double($0) * 7 * day), volumeKg: 1000) }
    let lifts = [Milestones.LiftInput(lift: .bench, weightKg: 80, date: t0, sessionID: "S0"),
                 Milestones.LiftInput(lift: .bench, weightKg: 100, date: t0.addingTimeInterval(70 * day), sessionID: "S10")]
    let awards = Milestones.compute(sessions: sessions, lifts: lifts, bodyweightKg: 80, calendar: calendar)
    let ids = Set(awards.map(\.id))
    #expect(ids.isSuperset(of: ["first_workout", "sessions_10", "streak_4", "streak_8", "streak_12", "volume_10000", "bw_bench_1.0", "bw_bench_1.25"]))
    #expect(!ids.contains("sessions_50") && !ids.contains("streak_26") && !ids.contains("bw_bench_1.5"))
    #expect(awards.first { $0.id == "sessions_10" }?.sessionID == "S9" && awards.first { $0.id == "bw_bench_1.25" }?.sessionID == "S10")
    // A missed week resets the streak.
    let gap = sessions.filter { $0.id != "S5" }
    #expect(!Set(Milestones.compute(sessions: gap, lifts: [], bodyweightKg: nil, calendar: calendar).map(\.id)).contains("streak_8"))
    #expect(Milestones.compute(sessions: sessions, lifts: lifts, bodyweightKg: nil, calendar: calendar).allSatisfy { $0.kind != .bodyweight })
    #expect(Milestones.Lift.matching(exerciseName: "Barbell Bench Press") == .bench && Milestones.Lift.matching(exerciseName: "Barbell Romanian Deadlift") == nil)
}
