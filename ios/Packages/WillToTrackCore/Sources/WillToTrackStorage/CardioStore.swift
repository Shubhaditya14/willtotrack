import Foundation
import GRDB
import WillToTrackModels

extension CardioTemplate: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "cardio_template"
}

extension CardioSession: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "cardio_session"
}

extension CardioStepResult: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "cardio_step"
}

extension CardioSplit: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "cardio_split"
}

extension AppDatabase {
    // MARK: Plans

    public func observeCardioTemplates() -> some AsyncSequence<[CardioTemplate], any Error> {
        ValueObservation.tracking { db in try CardioTemplate.order(Column("updated_at").desc).fetchAll(db) }
            .removeDuplicates()
            .values(in: writer)
    }

    public func cardioTemplate(id: String) async throws -> CardioTemplate? {
        try await writer.read { db in try CardioTemplate.fetchOne(db, key: id) }
    }

    public func saveCardioTemplate(_ template: CardioTemplate) async throws {
        var t = template
        t.updatedAt = Date()
        try await writer.write { [t] db in try t.upsert(db) }
    }

    public func deleteCardioTemplate(id: String) async throws {
        _ = try await writer.write { db in try CardioTemplate.deleteOne(db, key: id) }
    }

    // MARK: Analysis

    /// Replaces one workout's analysis (session, steps, splits).
    public func saveCardioAnalysis(_ analysis: CardioAnalysis) async throws {
        try await writer.write { db in
            try CardioSession.deleteOne(db, key: analysis.session.id)   // cascades to steps and splits
            try analysis.session.insert(db)
            for step in analysis.steps { try step.insert(db) }
            for split in analysis.splits { try split.insert(db) }
        }
    }

    public func cardioAnalysis(id: String) async throws -> CardioAnalysis? {
        try await writer.read { db in
            guard let session = try CardioSession.fetchOne(db, key: id) else { return nil }
            let steps = try CardioStepResult.filter(Column("session_id") == id).order(Column("position")).fetchAll(db)
            let splits = try CardioSplit.filter(Column("session_id") == id).order(Column("position")).fetchAll(db)
            return CardioAnalysis(session: session, steps: steps, splits: splits)
        }
    }

    public func observeCardioSessions() -> some AsyncSequence<[CardioSession], any Error> {
        ValueObservation.tracking { db in try CardioSession.order(Column("start").desc).fetchAll(db) }
            .removeDuplicates()
            .values(in: writer)
    }

    // MARK: Zones

    /// My zone override: five lower bpm edges, or nil for Karvonen.
    public func zoneOverride() async throws -> [Double]? {
        guard let text = try await profileValue("zones_bpm") else { return nil }
        let values = text.split(separator: ",").compactMap { Double($0) }
        return values.count == 5 ? values : nil
    }

    public func setZoneOverride(_ lowerBPM: [Double]?) async throws {
        try await setProfileValue("zones_bpm", lowerBPM.map { $0.map { String(Int($0.rounded())) }.joined(separator: ",") })
    }
}
