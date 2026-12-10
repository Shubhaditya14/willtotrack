import Foundation
import Testing
@testable import WillToTrackAlgorithms

/// research/fixtures/journal.json, written by `uv run write-fixtures`.
private let fixtureURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // WillToTrackAlgorithmsTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // WillToTrackCore
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()  // ios
    .deletingLastPathComponent()  // repo root
    .appending(path: "research/fixtures/journal.json")

private func cases(_ function: String) throws -> [[String: Any]] {
    let doc = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as? [String: Any])
    let functions = try #require(doc["functions"] as? [String: Any])
    return try #require(functions[function] as? [[String: Any]])
}

private func close(_ a: Double, _ b: Any?) -> Bool {
    guard let b = (b as? NSNumber)?.doubleValue else { return false }
    return abs(a - b) <= 1e-9 + 1e-9 * abs(b)
}

@Test func groupDifferenceMatchesPythonFixtures() throws {
    for c in try cases("group_difference") {
        let input = try #require(c["input"] as? [String: Any])
        let result = JournalStats.groupDifference(
            isYes: try #require(input["is_yes"] as? [Bool]),
            values: try #require((input["values"] as? [NSNumber])?.map(\.doubleValue)),
            blockLength: try #require(input["block_length"] as? Int),
            resamples: try #require(input["resamples"] as? Int),
            seed: UInt64(try #require(input["seed"] as? Int)))
        let name = c["name"] as? String ?? "?"
        guard let expected = c["expected"] as? [String: Any] else {
            #expect(result == nil, "\(name)")
            continue
        }
        let r = try #require(result, "\(name)")
        #expect(close(r.meanYes, expected["mean_yes"]) && close(r.meanNo, expected["mean_no"]), "\(name)")
        #expect(close(r.difference, expected["difference"]), "\(name)")
        #expect(close(r.ciLow, expected["ci_low"]) && close(r.ciHigh, expected["ci_high"]), "\(name)")
        #expect(r.nYes == expected["n_yes"] as? Int && r.nNo == expected["n_no"] as? Int, "\(name)")
        #expect(r.resamplesUsed == expected["resamples_used"] as? Int, "\(name)")
    }
}

@Test func streakAndConsistencyMatchPythonFixtures() throws {
    for c in try cases("current_streak") {
        let input = try #require(c["input"] as? [String: Any])
        #expect(JournalStats.currentStreak(days: try #require(input["days"] as? [Int]),
                                           today: try #require(input["today"] as? Int))
                == c["expected"] as? Int, "\(c["name"] ?? "")")
    }
    for c in try cases("consistency") {
        let input = try #require(c["input"] as? [String: Any])
        let value = JournalStats.consistency(days: try #require(input["days"] as? [Int]),
                                             firstDay: try #require(input["first_day"] as? Int),
                                             today: try #require(input["today"] as? Int))
        #expect(close(value, c["expected"]), "\(c["name"] ?? "")")
    }
}

@Test func splitMixIsDeterministic() {
    var a = SplitMix64(seed: 42), b = SplitMix64(seed: 42)
    let draws = (0..<5).map { _ in a.next() }
    #expect(draws == (0..<5).map { _ in b.next() } && Set(draws).count == 5)
}
