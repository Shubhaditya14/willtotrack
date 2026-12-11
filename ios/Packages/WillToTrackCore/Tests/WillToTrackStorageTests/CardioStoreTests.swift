import Foundation
import GRDB
import Testing
@testable import WillToTrackModels
@testable import WillToTrackStorage

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

@Test func cardioTemplatesRoundTripThePlanAsJSON() async throws {
    let db = try AppDatabase.inMemory()
    var template = CardioTemplate(name: "4×4", plan: CardioPlan.Preset.norwegian4x4.plan)
    try await db.saveCardioTemplate(template)
    let read = try #require(try await db.cardioTemplate(id: template.id))
    #expect(read.plan == template.plan && read.plan.flatSteps.count == 1 + 8 + 1)
    #expect(read.plan.plannedSeconds.seconds == 10 * 60 + 4 * 7 * 60 && !read.plan.plannedSeconds.isComplete)
    let json = try await db.writer.read { db in try String.fetchOne(db, sql: "SELECT structure FROM cardio_template") }
    #expect(json?.contains("percentHRMax") == true)
    template.name = "Norwegian"
    try await db.saveCardioTemplate(template)
    try await db.deleteCardioTemplate(id: template.id)
    #expect(try await db.cardioTemplate(id: template.id) == nil)
}

@Test func cardioAnalysisIsReplacedAndCascades() async throws {
    let db = try AppDatabase.inMemory()
    let template = CardioTemplate(name: "Tempo", plan: CardioPlan.Preset.tempo20.plan)
    try await db.saveCardioTemplate(template)
    let session = CardioSession(id: "HK-1", templateID: template.id, planName: "Tempo", start: t0,
                                end: t0.addingTimeInterval(2400), activity: "running", durationS: 2400,
                                zoneLowerBPM: [121, 135, 149, 162, 176], zoneSeconds: [60, 300, 600, 900, 500, 40],
                                alignment: "plan")
    let steps = [CardioStepResult(sessionID: "HK-1", position: 0, kind: "warmup", block: nil, iteration: nil,
                                  goal: "time 600 s", target: nil, startS: 0, endS: 600),
                 CardioStepResult(sessionID: "HK-1", position: 1, kind: "work", block: 0, iteration: 1,
                                  goal: "time 1200 s", target: "hr 167–175 bpm", startS: 600, endS: 1800,
                                  meanHR: 170, inFraction: 0.8, hit: true)]
    let splits = [CardioSplit(sessionID: "HK-1", position: 1, distanceM: 1000, seconds: 290)]
    try await db.saveCardioAnalysis(CardioAnalysis(session: session, steps: steps, splits: splits))
    try await db.saveCardioAnalysis(CardioAnalysis(session: session, steps: steps, splits: splits))   // replace, no PK clash
    let read = try #require(try await db.cardioAnalysis(id: "HK-1"))
    #expect(read.steps.map(\.hit) == [nil, true] && read.splits.first?.paceSPerKm == 290)
    #expect(read.session.zoneSeconds == [60, 300, 600, 900, 500, 40] && read.session.zoneLowerBPM?.first == 121)
    try await db.deleteCardioTemplate(id: template.id)
    #expect(try await db.cardioAnalysis(id: "HK-1")?.session.templateID == nil)   // SET NULL keeps the analysis
}

@Test func zoneOverrideRoundTrips() async throws {
    let db = try AppDatabase.inMemory()
    #expect(try await db.zoneOverride() == nil)
    try await db.setZoneOverride([120.4, 134, 148, 162, 176])
    #expect(try await db.zoneOverride() == [120, 134, 148, 162, 176])
    try await db.setZoneOverride(nil)
    #expect(try await db.zoneOverride() == nil)
}

@Test func workoutLoadAcceptsOverlapAfterRebuild() async throws {
    let db = try AppDatabase.inMemory()
    let load = WorkoutLoad(id: "HK-2", date: "2026-12-11", start: t0, end: t0.addingTimeInterval(600),
                           activity: "running", source: .overlap, load: 0, hrCoverage: 0.9, sessionID: nil)
    try await db.saveDailyMetrics([], loads: [load], loadsFrom: "2026-12-11")
    #expect(try await db.workoutLoads(date: "2026-12-11").first?.source == .overlap)
}

@Test func presetsAreWellFormed() {
    for preset in CardioPlan.Preset.allCases {
        let steps = preset.plan.flatSteps
        #expect(!steps.isEmpty && steps.contains { $0.step.kind == .work }, "\(preset)")
    }
    let zones = HeartRateZones(lowerBPM: [121, 135, 149, 162, 176], hrMax: 190, hrRest: 52, source: "karvonen")
    #expect(zones.range(2) == 135...149 && zones.range(5) == 176...190)
}
