import Foundation
import GRDB
import WillToTrackModels

/// One set's stored cardio cost (set_metrics row).
public struct SetMetricsRow: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "set_metrics"
    public var setID: String
    public var hrRise: Double?
    public var hrCost: Double?
    public var hrr60: Double?
    public var drift: Double?
    public var baselineBPM: Double?
    public var peakBPM: Double?
    public var samples: Int?
    public var quality: String?
    public var computedAt: Date
    public var algoVersion: Int

    public init(setID: String, hrRise: Double?, hrCost: Double?, hrr60: Double?, drift: Double?,
                baselineBPM: Double?, peakBPM: Double?, samples: Int?, quality: String?,
                computedAt: Date, algoVersion: Int) {
        self.setID = setID
        self.hrRise = hrRise
        self.hrCost = hrCost
        self.hrr60 = hrr60
        self.drift = drift
        self.baselineBPM = baselineBPM
        self.peakBPM = peakBPM
        self.samples = samples
        self.quality = quality
        self.computedAt = computedAt
        self.algoVersion = algoVersion
    }

    public enum CodingKeys: String, CodingKey {
        case drift, samples, quality, hrr60
        case setID = "set_id"
        case hrRise = "hr_rise"
        case hrCost = "hr_cost"
        case baselineBPM = "baseline_bpm"
        case peakBPM = "peak_bpm"
        case computedAt = "computed_at"
        case algoVersion = "algo_version"
    }
}

/// One workout's computed loads (session_metrics row).
public struct SessionMetricsRow: Codable, Hashable, Sendable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "session_metrics"
    public var sessionID: String
    public var hkWorkoutUUID: String?
    public var hrTrimp: Double?
    public var hrMinutes: Double?
    public var hrCoverage: Double?
    public var srpeLoad: Double?
    public var hrRestBPM: Double?
    public var hrMaxBPM: Double?
    public var hrMaxSource: String?
    public var sex: String?
    public var computedAt: Date
    public var algoVersion: Int

    public init(sessionID: String, hkWorkoutUUID: String?, hrTrimp: Double?, hrMinutes: Double?,
                hrCoverage: Double?, srpeLoad: Double?, hrRestBPM: Double?, hrMaxBPM: Double?,
                hrMaxSource: String?, sex: String?, computedAt: Date, algoVersion: Int) {
        self.sessionID = sessionID
        self.hkWorkoutUUID = hkWorkoutUUID
        self.hrTrimp = hrTrimp
        self.hrMinutes = hrMinutes
        self.hrCoverage = hrCoverage
        self.srpeLoad = srpeLoad
        self.hrRestBPM = hrRestBPM
        self.hrMaxBPM = hrMaxBPM
        self.hrMaxSource = hrMaxSource
        self.sex = sex
        self.computedAt = computedAt
        self.algoVersion = algoVersion
    }

    public enum CodingKeys: String, CodingKey {
        case sex
        case sessionID = "session_id"
        case hkWorkoutUUID = "hk_workout_uuid"
        case hrTrimp = "hr_trimp"
        case hrMinutes = "hr_minutes"
        case hrCoverage = "hr_coverage"
        case srpeLoad = "srpe_load"
        case hrRestBPM = "hr_rest_bpm"
        case hrMaxBPM = "hr_max_bpm"
        case hrMaxSource = "hr_max_source"
        case computedAt = "computed_at"
        case algoVersion = "algo_version"
    }
}

extension AppDatabase {
    /// Replaces a workout's computed metrics in one transaction and links its Apple workout.
    public func saveWorkoutMetrics(_ session: SessionMetricsRow, sets: [SetMetricsRow]) async throws {
        try await writer.write { db in
            try db.execute(sql: """
                DELETE FROM set_metrics WHERE set_id IN (SELECT id FROM set_log WHERE session_id = ?)
                """, arguments: [session.sessionID])
            for row in sets { try row.insert(db) }
            try session.upsert(db)
            try db.execute(sql: "UPDATE workout_session SET hk_workout_uuid = ? WHERE id = ?",
                           arguments: [session.hkWorkoutUUID, session.sessionID])
        }
    }

    public func workoutMetrics(sessionID: String) async throws -> (SessionMetricsRow?, [String: SetMetricsRow]) {
        try await writer.read { db in
            let session = try SessionMetricsRow.fetchOne(db, key: sessionID)
            let sets = try SetMetricsRow.fetchAll(db, sql: """
                SELECT m.* FROM set_metrics m JOIN set_log l ON l.id = m.set_id WHERE l.session_id = ?
                """, arguments: [sessionID])
            return (session, Dictionary(uniqueKeysWithValues: sets.map { ($0.setID, $0) }))
        }
    }

    /// Every good cardio cost logged for an exercise (for "82nd percentile for this exercise").
    public func setCostHistory(exerciseID: String) async throws -> [Double] {
        try await writer.read { db in
            try Double.fetchAll(db, sql: """
                SELECT m.hr_cost FROM set_metrics m JOIN set_log l ON l.id = m.set_id
                WHERE l.exercise_id = ? AND m.quality IS NULL AND m.hr_cost IS NOT NULL
                """, arguments: [exerciseID])
        }
    }

    // MARK: Profile (Banister constants, Tanaka fallback) and cached HRmax

    public func profileValue(_ key: String) async throws -> String? {
        try await writer.read { db in try meta("profile_\(key)", db) }
    }

    public func setProfileValue(_ key: String, _ value: String?) async throws {
        try await writer.write { db in
            if let value {
                try setMeta("profile_\(key)", value, db)
            } else {
                try db.execute(sql: "DELETE FROM app_meta WHERE key = ?", arguments: ["profile_\(key)"])
            }
        }
    }
}
