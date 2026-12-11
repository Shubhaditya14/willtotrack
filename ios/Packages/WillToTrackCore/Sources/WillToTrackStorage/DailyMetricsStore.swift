import Foundation
import GRDB
import WillToTrackModels

extension DailyMetrics: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "daily_metrics"
}

extension WorkoutLoad: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "workout_load"
}

extension AppDatabase {
    /// All days, oldest first (the pipeline recomputes the whole series from stored inputs).
    public func allDailyMetrics() async throws -> [DailyMetrics] {
        try await writer.read { db in try DailyMetrics.order(Column("date")).fetchAll(db) }
    }

    public func observeDailyMetrics() -> some AsyncSequence<[DailyMetrics], any Error> {
        ValueObservation.tracking { db in try DailyMetrics.order(Column("date")).fetchAll(db) }
            .removeDuplicates()
            .values(in: writer)
    }

    /// Writes the recomputed series and replaces workout loads from `loadsFrom` onwards.
    public func saveDailyMetrics(_ days: [DailyMetrics], loads: [WorkoutLoad], loadsFrom: String) async throws {
        try await writer.write { db in
            for day in days { try day.upsert(db) }
            try WorkoutLoad.filter(Column("date") >= loadsFrom).deleteAll(db)
            for load in loads { try load.upsert(db) }
        }
    }

    public func workoutLoad(id: String) async throws -> WorkoutLoad? {
        try await writer.read { db in try WorkoutLoad.fetchOne(db, key: id) }
    }

    public func workoutLoads(date: String) async throws -> [WorkoutLoad] {
        try await writer.read { db in
            try WorkoutLoad.filter(Column("date") == date).order(Column("start")).fetchAll(db)
        }
    }

    /// (sRPE, HR-TRIMP) of my app strength workouts that have both and usable HR (≥ 50%) — fits
    /// the §1b fallback factor.
    public func srpeTrimpPairs() async throws -> [(srpe: Double, trimp: Double)] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: """
                SELECT srpe_load, hr_trimp FROM session_metrics
                WHERE srpe_load > 0 AND hr_trimp IS NOT NULL AND hr_coverage >= 0.5
                """).map { (srpe: $0["srpe_load"], trimp: $0["hr_trimp"]) }
        }
    }

    /// Finished app workouts in a range with their stored loads (for the sRPE fallback).
    public func finishedSessions(from start: Date, to end: Date) async throws -> [(session: WorkoutSession, metrics: SessionMetricsRow?)] {
        try await writer.read { db in
            try WorkoutSession.filter(Column("ended_at") != nil && Column("started_at") >= start && Column("started_at") < end)
                .order(Column("started_at")).fetchAll(db)
                .map { ($0, try SessionMetricsRow.fetchOne(db, key: $0.id)) }
        }
    }

    /// widget_snapshot.json in the App Group (widgets read only this file — never SQLite).
    public static func writeWidgetSnapshot(_ snapshot: WidgetSnapshot, inGroupContainer container: URL? = appGroupContainer) throws {
        guard let container else { throw AppDatabaseError.appGroupUnavailable(AppGroup.identifier) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(snapshot).write(to: container.appending(path: "widget_snapshot.json"), options: .atomic)
    }
}
