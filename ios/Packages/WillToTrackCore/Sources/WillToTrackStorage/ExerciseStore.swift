import GRDB
import WillToTrackModels

extension Exercise: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "exercise"
}

extension AppDatabase {
    /// All exercises sorted by name; emits again whenever the table changes (e.g. after seeding).
    public func observeExercises() -> some AsyncSequence<[Exercise], any Error> {
        ValueObservation
            .tracking { db in try Exercise.order(Column("name").collating(.localizedCaseInsensitiveCompare)).fetchAll(db) }
            .values(in: writer)
    }

    public func exercise(id: String) async throws -> Exercise? {
        try await writer.read { db in try Exercise.fetchOne(db, key: id) }
    }

    public func exerciseCount() async throws -> Int {
        try await writer.read { db in try Exercise.fetchCount(db) }
    }

    /// The `dataset_version` of the last successful seed, if any.
    public func seededDatasetVersion() async throws -> String? {
        try await writer.read { db in try meta(ExerciseSeeding.versionKey, db) }
    }
}
