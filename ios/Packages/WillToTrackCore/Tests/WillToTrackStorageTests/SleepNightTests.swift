import Foundation
import Testing
@testable import WillToTrackModels

private let calendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/London")!
    return c
}()

/// 2026-12-10 at hh:mm London time (day offset -1 = the 9th).
private func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: 10 + day, hour: hour, minute: minute))!
}

private func seg(_ start: Date, _ end: Date, _ stage: SleepStage) -> SleepSegment {
    SleepSegment(start: start, end: end, stage: stage, source: "Apple Watch")
}

private let previousNight = [seg(at(23, day: -2), at(6, day: -1), .core)]
private let lastNight = [
    seg(at(23, 10, day: -1), at(23, 40, day: -1), .awake),
    seg(at(23, 40, day: -1), at(2), .core),
    seg(at(2), at(3), .deep),
    seg(at(4), at(6, 30), .rem),          // 1 h gap: same session
]

@Test func lastNightIsTheSessionEndingMostRecentlyBeforeNoon() throws {
    let night = try #require(SleepNight.lastNight(from: previousNight + lastNight, now: at(9),
                                                  calendar: calendar))
    #expect(night.start == at(23, 10, day: -1) && night.end == at(6, 30))
    #expect(night.stages[.core] == TimeInterval(2 * 3600 + 20 * 60))
    #expect(night.stages[.deep] == 3600 && night.stages[.rem] == 2.5 * 3600)
    #expect(night.asleep == night.stages[.core]! + 3600 + 2.5 * 3600)   // awake excluded
}

@Test func sessionsEndingAfterNoonAreIgnored() throws {
    let nap = [seg(at(14), at(15), .core)]
    let night = try #require(SleepNight.lastNight(from: lastNight + nap, now: at(18),
                                                  calendar: calendar))
    #expect(night.end == at(6, 30))
}

@Test func gapsLongerThanThreeHoursSplitSessions() {
    let split = [seg(at(1), at(2), .core), seg(at(5, 1), at(6), .core)]
    #expect(SleepNight.sessions(from: split).count == 2)
    #expect(SleepNight.sessions(from: [seg(at(1), at(2), .core), seg(at(5), at(6), .core)]).count == 1)
}

@Test func noSleepMeansNoNight() {
    #expect(SleepNight.lastNight(from: [], now: at(9), calendar: calendar) == nil)
    #expect(SleepNight.lastNight(from: [seg(at(5), at(6), .awake)], now: at(9),
                                 calendar: calendar) == nil)
}

@Test func fakeSourceHasRealisticValuesAndAnEmptyMode() async throws {
    let fake = FakeHealthDataSource()
    #expect(try await fake.latestRestingHeartRate()?.unit == "bpm")
    #expect(try await fake.lastNightSleep(now: .now)?.asleep ?? 0 > 6 * 3600)
    #expect(try await FakeHealthDataSource(hasData: false).latestVO2Max() == nil)
}
