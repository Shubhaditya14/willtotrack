import Foundation
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

@Test func dailyMetricsAndLoadsAreReplacedNotDuplicated() async throws {
    let db = try AppDatabase.inMemory()
    let days = (1...3).map { DailyMetrics(date: "2026-12-0\($0)", strain: Double($0 * 10)) }
    let loads = [WorkoutLoad(id: "HK-1", date: "2026-12-02", start: t0, end: t0.addingTimeInterval(3600),
                             activity: "running", source: .hr, load: 20, hrCoverage: 0.9, sessionID: nil)]
    try await db.saveDailyMetrics(days, loads: loads, loadsFrom: "2026-12-01")
    var updated = days
    updated[2].strainScore = 55
    try await db.saveDailyMetrics(updated, loads: [], loadsFrom: "2026-12-03")
    let saved = try await db.allDailyMetrics()
    #expect(saved.map(\.date) == ["2026-12-01", "2026-12-02", "2026-12-03"] && saved[2].strainScore == 55)
    #expect(try await db.workoutLoads(date: "2026-12-02").map(\.id) == ["HK-1"])   // before loadsFrom: kept
}

@Test func widgetSnapshotIsWrittenToTheGroupContainer() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let snapshot = WidgetSnapshot(date: "2026-12-10", generatedAt: t0,
                                  recovery: .init(value: 72, calibratingRemaining: 0),
                                  strain: .init(value: nil, calibratingRemaining: 5),
                                  sleep: .init(value: 96, calibratingRemaining: 0), status: "Good day to push.")
    try AppDatabase.writeWidgetSnapshot(snapshot, inGroupContainer: folder)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let read = try decoder.decode(WidgetSnapshot.self, from: Data(contentsOf: folder.appending(path: "widget_snapshot.json")))
    #expect(read == snapshot)
}

@Test func statusLineFollowsTheRules() {
    var day = DailyMetrics(date: "d", rhr: 58, rhrBaseline: 54, hrvFlag: -1, recovery: 28, sleepScore: 80)
    #expect(TodayStatus.line(day) == "HRV below your normal range, RHR +4 bpm, short on sleep — take it easier today.")
    day = DailyMetrics(date: "d", rhr: 53, rhrBaseline: 54, recovery: 81, sleepScore: 101)
    #expect(TodayStatus.line(day) == "Good day to push.")
    day = DailyMetrics(date: "d", recovery: nil)
    #expect(TodayStatus.line(day).hasPrefix("Recovery is calibrating"))
    day = DailyMetrics(date: "d", hrvFlag: 1, recovery: 50)
    #expect(TodayStatus.line(day) == "HRV above your normal range — train as planned, keep intensity in check.")
}
