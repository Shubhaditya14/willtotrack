import Foundation
import Testing
@testable import WillToTrackAlgorithms

private func optionals(_ value: Any?) -> [Double?] {
    (value as? [Any])?.map { ($0 as? NSNumber)?.doubleValue } ?? []
}

private func allClose(_ got: [Double?], _ expected: Any?) -> Bool {
    let e = optionals(expected)
    return got.count == e.count && zip(got, e).allSatisfy { Fixture.close($0, $1.map { NSNumber(value: $0) }) }
}

@Test func fitnessFatigueMatchesPython() throws {
    for c in try Fixture.cases("load", "fitness_fatigue") {
        let input = try #require(c["input"] as? [String: Any])
        let r = LoadModel.fitnessFatigue(dailyLoad: Fixture.doubles(input["daily_load"]),
                                         tauFitness: Fixture.double(input["tau_fitness"]) ?? LoadModel.tauFitnessDays,
                                         tauFatigue: Fixture.double(input["tau_fatigue"]) ?? LoadModel.tauFatigueDays,
                                         initialFitness: Fixture.double(input["initial_fitness"]) ?? 0,
                                         initialFatigue: Fixture.double(input["initial_fatigue"]) ?? 0)
        let e = try #require(c["expected"] as? [String: Any])
        #expect(allClose(r.fitness, e["fitness"]) && allClose(r.fatigue, e["fatigue"]) && allClose(r.form, e["form"]),
                "\(c["name"] ?? "")")
    }
    for c in try Fixture.cases("load", "session_rpe_load") {
        let input = try #require(c["input"] as? [String: Any])
        #expect(Fixture.close(LoadModel.sessionRPELoad(rpe: try #require(Fixture.double(input["session_rpe"])),
                                                      minutes: try #require(Fixture.double(input["duration_min"]))),
                              c["expected"]))
    }
}

@Test func hrvBaselineMatchesPython() throws {
    for c in try Fixture.cases("hrv_baseline", "hrv_baseline") {
        let input = try #require(c["input"] as? [String: Any])
        let r = HRVBaseline.compute(dailyLnHRV: optionals(input["daily_ln_hrv"]),
                                    rollingDays: input["rolling_days"] as? Int ?? 7,
                                    rollingMinDays: input["rolling_min_days"] as? Int ?? 3,
                                    baselineDays: input["baseline_days"] as? Int ?? 60,
                                    baselineMinDays: input["baseline_min_days"] as? Int ?? 14)
        let e = try #require(c["expected"] as? [String: Any])
        let name = c["name"] as? String ?? ""
        #expect(allClose(r.rollingMean, e["rolling_mean"]) && allClose(r.baselineMean, e["baseline_mean"]), "\(name)")
        #expect(allClose(r.baselineSD, e["baseline_sd"]) && allClose(r.lower, e["lower"]) && allClose(r.upper, e["upper"]), "\(name)")
        #expect(r.flag == (e["flag"] as? [Int] ?? []), "\(name)")
    }
}

@Test func recoveryMatchesPython() throws {
    for c in try Fixture.cases("recovery", "z_score") {
        let input = try #require(c["input"] as? [String: Any])
        #expect(Fixture.close(Recovery.zScore(Fixture.double(input["value"]), mean: Fixture.double(input["baseline_mean"]),
                                              sd: Fixture.double(input["baseline_sd"])), c["expected"]), "\(c["name"] ?? "")")
    }
    for c in try Fixture.cases("recovery", "recovery_score") {
        let input = try #require(c["input"] as? [String: Any])
        let w = input["weights"] as? [String: Any]
        let r = Recovery.score(hrvZ: Fixture.double(input["hrv_z"]), rhrZ: Fixture.double(input["rhr_z"]),
                               sleepZ: Fixture.double(input["sleep_z"]),
                               weights: (Fixture.double(w?["hrv"]) ?? 1, Fixture.double(w?["rhr"]) ?? 1,
                                         Fixture.double(w?["sleep"]) ?? 1))
        let e = try #require(c["expected"] as? [String: Any])
        let components = e["components"] as? [String: Any] ?? [:]
        #expect(Fixture.close(r.score, e["score"]), "\(c["name"] ?? "")")
        #expect(Fixture.close(r.hrv, components["hrv"]) && Fixture.close(r.rhr, components["rhr"])
                && Fixture.close(r.sleep, components["sleep"]), "\(c["name"] ?? "")")
    }
}

@Test func dailyScoresMatchPython() throws {
    for c in try Fixture.cases("scores", "strain_score") {
        let input = try #require(c["input"] as? [String: Any])
        let r = DailyScores.strain(load: try #require(Fixture.double(input["load"])),
                                   previousLoads: Fixture.doubles(input["previous_loads"]))
        let e = try #require(c["expected"] as? [String: Any])
        #expect(Fixture.close(r.value, e["score"]) && Fixture.close(r.reference, e["reference"]), "\(c["name"] ?? "")")
        #expect(r.calibratingRemaining == e["calibrating_remaining"] as? Int, "\(c["name"] ?? "")")
    }
    for c in try Fixture.cases("scores", "sleep_need") {
        let input = try #require(c["input"] as? [String: Any])
        let r = DailyScores.sleepNeed(previousAsleepMinutes: Fixture.doubles(input["previous_asleep_min"]))
        let e = try #require(c["expected"] as? [String: Any])
        #expect(Fixture.close(r.value, e["need_min"]) && r.calibratingRemaining == e["calibrating_remaining"] as? Int,
                "\(c["name"] ?? "")")
    }
    for c in try Fixture.cases("scores", "sleep_score") {
        let input = try #require(c["input"] as? [String: Any])
        #expect(Fixture.close(DailyScores.sleepScore(asleepMinutes: Fixture.double(input["asleep_min"]),
                                                     needMinutes: Fixture.double(input["need_min"])), c["expected"]))
    }
    for c in try Fixture.cases("scores", "srpe_trimp_factor") {
        let input = try #require(c["input"] as? [String: Any])
        let pairs = (input["pairs"] as? [[NSNumber]] ?? []).map { (srpe: $0[0].doubleValue, trimp: $0[1].doubleValue) }
        #expect(Fixture.close(DailyScores.srpeTrimpFactor(pairs: pairs), c["expected"]), "\(c["name"] ?? "")")
    }
}

@Test func dailySeriesMatchesPython() throws {
    for c in try Fixture.cases("daily", "daily_series") {
        let input = try #require(c["input"] as? [String: Any])
        let days = DailySeries.compute(rhr: optionals(input["rhr"]), lnHRV: optionals(input["ln_hrv"]),
                                       sleepMinutes: optionals(input["sleep_min"]), load: Fixture.doubles(input["load"]))
        let expected = try #require(c["expected"] as? [[String: Any]])
        #expect(days.count == expected.count)
        for (i, (d, e)) in zip(days, expected).enumerated() {
            let comps = e["recovery_components"] as? [String: Any] ?? [:]
            let pairs: [(Double?, Any?)] = [
                (d.fitness, e["fitness"]), (d.fatigue, e["fatigue"]), (d.form, e["form"]),
                (d.hrvRolling, e["hrv_rolling"]), (d.hrvBaseline, e["hrv_baseline"]), (d.hrvBaselineSD, e["hrv_baseline_sd"]),
                (d.hrvLower, e["hrv_lower"]), (d.hrvUpper, e["hrv_upper"]),
                (d.rhrBaseline, e["rhr_baseline"]), (d.rhrBaselineSD, e["rhr_baseline_sd"]),
                (d.sleepBaseline, e["sleep_baseline"]), (d.sleepBaselineSD, e["sleep_baseline_sd"]),
                (d.recovery.score, e["recovery"]), (d.recovery.hrv, comps["hrv"]), (d.recovery.rhr, comps["rhr"]),
                (d.recovery.sleep, comps["sleep"]), (d.strain.value, e["strain_score"]),
                (d.strain.reference, e["strain_reference"]), (d.sleepNeed.value, e["sleep_need"]),
                (d.sleepScore, e["sleep_score"]),
            ]
            #expect(pairs.allSatisfy { Fixture.close($0.0, $0.1) }, "day \(i)")
            #expect(d.hrvFlag == e["hrv_flag"] as? Int && d.recoveryCalibrating == e["recovery_calibrating"] as? Int
                    && d.strain.calibratingRemaining == e["strain_calibrating"] as? Int
                    && d.sleepNeed.calibratingRemaining == e["sleep_calibrating"] as? Int, "day \(i)")
        }
    }
}
