import Foundation
import Testing
@testable import WillToTrackAlgorithms

@Test func heartRateInputsMatchPython() throws {
    for c in try Fixture.cases("heart_rate", "hr_max_tanaka") {
        let input = try #require(c["input"] as? [String: Any])
        #expect(Fixture.close(HeartRateMetrics.hrMaxTanaka(ageYears: try #require(Fixture.double(input["age_years"]))),
                              c["expected"]), "\(c["name"] ?? "")")
    }
    for c in try Fixture.cases("heart_rate", "percent_hrr") {
        let input = try #require(c["input"] as? [String: Any])
        let rest = try #require(Fixture.double(input["hr_rest"])), max = try #require(Fixture.double(input["hr_max"]))
        let got = Fixture.doubles(input["hr"]).map { HeartRateMetrics.percentHRR($0, hrRest: rest, hrMax: max) }
        let expected = Fixture.doubles(c["expected"])
        #expect(got.count == expected.count && zip(got, expected).allSatisfy { Fixture.close($0, $1) })
    }
    for c in try Fixture.cases("heart_rate", "observed_hr_max") {
        let input = try #require(c["input"] as? [String: Any])
        let got = HeartRateMetrics.observedHRMax(Fixture.doubles(input["hr"]),
                                                 minConsecutive: input["min_consecutive"] as? Int ?? 2,
                                                 toleranceBPM: Fixture.double(input["tolerance_bpm"]) ?? 3)
        #expect(Fixture.close(got, c["expected"]), "\(c["name"] ?? "")")
    }
}

@Test func banisterTrimpMatchesPython() throws {
    for c in try Fixture.cases("trimp", "banister_trimp") {
        let input = try #require(c["input"] as? [String: Any])
        let result = HeartRateMetrics.banisterTrimp(
            timesS: Fixture.doubles(input["times_s"]), hr: Fixture.doubles(input["hr"]),
            hrRest: try #require(Fixture.double(input["hr_rest"])), hrMax: try #require(Fixture.double(input["hr_max"])),
            sex: try #require(HeartRateMetrics.Sex(rawValue: input["sex"] as? String ?? "")))
        let expected = try #require(c["expected"] as? [String: Any])
        #expect(Fixture.close(result.trimp, expected["trimp"]), "\(c["name"] ?? "")")
        #expect(Fixture.close(result.minutesCounted, expected["minutes_counted"]), "\(c["name"] ?? "")")
    }
}

@Test func hrr60MatchesPython() throws {
    for c in try Fixture.cases("recovery", "hrr60") {
        let input = try #require(c["input"] as? [String: Any])
        let got = HeartRateMetrics.hrr60(timesS: Fixture.doubles(input["times_s"]), hr: Fixture.doubles(input["hr"]),
                                         windowStartS: Fixture.double(input["window_start_s"]),
                                         windowEndS: Fixture.double(input["window_end_s"]))
        #expect(Fixture.close(got, c["expected"]), "\(c["name"] ?? "")")
    }
}

@Test func setCostMatchesPython() throws {
    for c in try Fixture.cases("set_cost", "set_costs") {
        let input = try #require(c["input"] as? [String: Any])
        let sets = try #require(input["sets"] as? [[String: Any]]).map {
            SetCost.SetInput(startS: Fixture.double($0["start_s"]), endS: Fixture.double($0["end_s"]) ?? 0,
                             key: $0["key"] as? String ?? "")
        }
        let results = SetCost.compute(sets: sets, timesS: Fixture.doubles(input["times_s"]), hr: Fixture.doubles(input["hr"]),
                                      hrRest: try #require(Fixture.double(input["hr_rest"])),
                                      hrMax: try #require(Fixture.double(input["hr_max"])))
        let expected = try #require(c["expected"] as? [[String: Any]])
        #expect(results.count == expected.count)
        for (r, e) in zip(results, expected) {
            #expect(r.quality?.rawValue == e["quality"] as? String)
            #expect(Fixture.close(r.riseBPM, e["rise_bpm"]) && Fixture.close(r.costHRRMin, e["cost_hrr_min"]))
            #expect(Fixture.close(r.hrr60BPM, e["hrr60_bpm"]) && Fixture.close(r.drift, e["drift"]))
            #expect(Fixture.close(r.baselineBPM, e["baseline_bpm"]) && Fixture.close(r.peakBPM, e["peak_bpm"]))
            #expect(r.samples == e["samples"] as? Int)
        }
    }
}
