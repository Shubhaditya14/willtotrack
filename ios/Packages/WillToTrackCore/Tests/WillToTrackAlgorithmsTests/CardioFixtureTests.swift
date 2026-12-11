import Foundation
import Testing
@testable import WillToTrackAlgorithms

private func input(_ c: [String: Any]) throws -> [String: Any] { try #require(c["input"] as? [String: Any]) }
private func spans(_ v: Any?) -> [CardioMetrics.Span] {
    (v as? [[NSNumber]] ?? []).map { .init(start: $0[0].doubleValue, end: $0[1].doubleValue) }
}
private func samples(_ v: Any?) -> [CardioMetrics.DistanceSample] {
    (v as? [[NSNumber]] ?? []).map { .init(start: $0[0].doubleValue, end: $0[1].doubleValue, meters: $0[2].doubleValue) }
}
private func allClose(_ a: [Double], _ b: Any?) -> Bool {
    let e = Fixture.doubles(b)
    return a.count == e.count && zip(a, e).allSatisfy { Fixture.close($0, $1) }
}

@Test func edwardsTrimpMatchesPython() throws {
    for c in try Fixture.cases("trimp", "edwards_trimp") {
        let i = try input(c)
        let r = HeartRateMetrics.edwardsTrimp(timesS: Fixture.doubles(i["times_s"]), hr: Fixture.doubles(i["hr"]),
                                              hrMax: try #require(Fixture.double(i["hr_max"])))
        let e = try #require(c["expected"] as? [String: Any])
        #expect(Fixture.close(r.trimp, e["trimp"]) && Fixture.close(r.minutesCounted, e["minutes_counted"]), "\(c["name"] ?? "")")
    }
}

@Test func zonesAndTimeInZonesMatchPython() throws {
    for c in try Fixture.cases("cardio", "hr_zones") {
        let i = try input(c)
        let bounds = i["bounds"].map(Fixture.doubles) ?? CardioMetrics.defaultZoneBounds
        let got = CardioMetrics.hrZones(hrRest: try #require(Fixture.double(i["hr_rest"])),
                                        hrMax: try #require(Fixture.double(i["hr_max"])), bounds: bounds)
        #expect(allClose(got, c["expected"]), "\(c["name"] ?? "")")
    }
    for c in try Fixture.cases("cardio", "time_in_zones") {
        let i = try input(c)
        let got = CardioMetrics.timeInZones(timesS: Fixture.doubles(i["times_s"]), hr: Fixture.doubles(i["hr"]),
                                            lowerBPM: Fixture.doubles(i["lower_bpm"]))
        #expect(allClose(got, c["expected"]), "\(c["name"] ?? "")")
    }
}

@Test func splitsMatchPython() throws {
    for c in try Fixture.cases("cardio", "splits") {
        let i = try input(c)
        let got = CardioMetrics.splits(distance: samples(i["distance_samples"]), pauses: spans(i["pauses"]),
                                       splitM: Fixture.double(i["split_m"]) ?? 1000)
        let e = try #require(c["expected"] as? [[String: Any]])
        #expect(got.count == e.count, "\(c["name"] ?? "")")
        for (g, x) in zip(got, e) {
            #expect(g.index == x["index"] as? Int && Fixture.close(g.distanceM, x["distance_m"])
                    && Fixture.close(g.seconds, x["seconds"]), "\(c["name"] ?? "") split \(g.index)")
        }
    }
}

@Test func stepWindowsMatchPython() throws {
    for c in try Fixture.cases("cardio", "step_windows") {
        let i = try input(c)
        let goals: [CardioMetrics.Goal] = try #require(i["goals"] as? [[String: Any]]).map { g in
            switch g["kind"] as? String {
            case "time": .time(Fixture.double(g["value"]) ?? 0)
            case "distance": .distance(Fixture.double(g["value"]) ?? 0)
            default: .open
            }
        }
        let got = CardioMetrics.stepWindows(goals: goals, durationS: try #require(Fixture.double(i["duration_s"])),
                                            pauses: spans(i["pauses"]), distance: samples(i["distance_samples"]))
        let e = try #require(c["expected"] as? [Any])
        #expect(got.count == e.count, "\(c["name"] ?? "")")
        for (g, x) in zip(got, e) {
            let pair = x as? [NSNumber]
            #expect(g == nil ? pair == nil
                    : pair.map { Fixture.close(g!.start, $0[0]) && Fixture.close(g!.end, $0[1]) } == true,
                    "\(c["name"] ?? "")")
        }
    }
}

@Test func targetsMatchPython() throws {
    for c in try Fixture.cases("cardio", "hr_target_result") {
        let i = try input(c)
        let r = CardioMetrics.hrTargetResult(
            timesS: Fixture.doubles(i["times_s"]), hr: Fixture.doubles(i["hr"]),
            startS: try #require(Fixture.double(i["start_s"])), endS: try #require(Fixture.double(i["end_s"])),
            low: try #require(Fixture.double(i["low"])), high: try #require(Fixture.double(i["high"])))
        let e = try #require(c["expected"] as? [String: Any])
        #expect(Fixture.close(r.scoredS, e["scored_s"]) && Fixture.close(r.inFraction, e["in_fraction"])
                && Fixture.close(r.belowFraction, e["below_fraction"]) && Fixture.close(r.aboveFraction, e["above_fraction"])
                && Fixture.close(r.meanHR, e["mean_hr"]) && r.hit == (e["hit"] as? Bool), "\(c["name"] ?? "")")
    }
    for c in try Fixture.cases("cardio", "pace_target_result") {
        let i = try input(c)
        let r = CardioMetrics.paceTargetResult(
            distance: samples(i["distance_samples"]), pauses: spans(i["pauses"]),
            startS: try #require(Fixture.double(i["start_s"])), endS: try #require(Fixture.double(i["end_s"])),
            fastSPerKm: try #require(Fixture.double(i["fast_s_per_km"])),
            slowSPerKm: try #require(Fixture.double(i["slow_s_per_km"])))
        let e = try #require(c["expected"] as? [String: Any])
        #expect(Fixture.close(r.distanceM, e["distance_m"]) && Fixture.close(r.paceSPerKm, e["pace_s_per_km"])
                && r.hit == (e["hit"] as? Bool), "\(c["name"] ?? "")")
    }
}

@Test func dedupeOverlapsMatchesPython() throws {
    for c in try Fixture.cases("cardio", "dedupe_overlaps") {
        let i = try input(c)
        let workouts = try #require(i["workouts"] as? [[String: Any]]).map {
            CardioMetrics.OverlapInput(startS: Fixture.double($0["start_s"]) ?? 0, endS: Fixture.double($0["end_s"]) ?? 0,
                                       coverage: Fixture.double($0["coverage"]) ?? 0)
        }
        let got = CardioMetrics.dedupeOverlaps(workouts)
        let e = try #require(c["expected"] as? [[String: Any]])
        #expect(got == e.map { .init(duplicate: $0["duplicate"] as? Bool ?? false, exclude: spans($0["exclude"])) },
                "\(c["name"] ?? "")")
    }
}
