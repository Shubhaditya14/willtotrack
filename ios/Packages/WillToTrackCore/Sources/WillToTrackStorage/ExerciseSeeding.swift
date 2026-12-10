import Foundation
import GRDB
import WillToTrackModels

/// The bundled `exercises.json` written by scripts/import_exercises.py.
public struct ExerciseLibraryFile: Decodable, Sendable {
    public var datasetVersion: String
    public var muscles: [Muscle]
    public var attributions: [DatasetAttribution]
    public var exercises: [Entry]

    enum CodingKeys: String, CodingKey {
        case datasetVersion = "dataset_version"
        case muscles, attributions, exercises
    }

    public struct Entry: Decodable, Sendable {
        var id: String
        var source: String
        var sourceID: String
        var name: String
        var category: ExerciseCategory
        var equipment: Equipment
        var primaryMuscles: [Muscle]
        var secondaryMuscles: [Muscle]
        var level: String?
        var mechanic: String?
        var force: String?
        var instructions: [String]
        var demo: Demo?

        struct Demo: Decodable, Sendable {
            var kind: String           // "gif" | "frames"
            var files: [String]
            var thumbnail: String?
            var attribution: String?
        }

        enum CodingKeys: String, CodingKey {
            case id, source, name, category, equipment, level, mechanic, force, instructions, demo
            case sourceID = "source_id"
            case primaryMuscles = "primary_muscles"
            case secondaryMuscles = "secondary_muscles"
        }

        var exercise: Exercise {
            Exercise(
                id: id, name: name, category: category, equipment: equipment,
                primaryMuscles: primaryMuscles, secondaryMuscles: secondaryMuscles,
                level: level, mechanic: mechanic, force: force, instructions: instructions,
                demoKind: demo.map { $0.kind == "gif" ? .datasetGIF : .datasetFrames } ?? .none,
                demoFiles: demo?.files ?? [], thumbnail: demo?.thumbnail,
                attribution: demo?.attribution, source: source, sourceID: sourceID)
        }
    }

    public static func load(from url: URL) throws -> ExerciseLibraryFile {
        try JSONDecoder().decode(ExerciseLibraryFile.self, from: Data(contentsOf: url))
    }
}

public struct SeedResult: Equatable, Sendable {
    public var inserted = 0
    public var updated = 0
    /// Dataset rows left alone because I edited them.
    public var keptUserEdits = 0
    /// True when the stored dataset_version already matched: nothing was read or written.
    public var upToDate = false
}

enum ExerciseSeeding {
    static let versionKey = "exercise_dataset_version"
}

extension AppDatabase {
    /// Loads `exercises.json` and seeds if its `dataset_version` differs from the stored one.
    /// Runs off the main thread (`@concurrent`): decoding ~2 MB of JSON takes a moment.
    @concurrent
    public func seedExercisesIfNeeded(from url: URL) async throws -> SeedResult {
        let library = try ExerciseLibraryFile.load(from: url)
        return try await writer.write { db in try seedExercises(library, db) }
    }

    /// Idempotent upsert of dataset rows in one transaction:
    /// - new dataset exercises are inserted;
    /// - unchanged rows are not written; changed rows are updated, keeping my `archived` choice;
    /// - custom rows (`is_custom`) and dataset rows I edited (`user_edited`) are never touched;
    /// - rows that disappeared from the dataset stay (workouts may reference them).
    func seedExercises(_ library: ExerciseLibraryFile, _ db: Database) throws -> SeedResult {
        var result = SeedResult()
        guard try meta(ExerciseSeeding.versionKey, db) != library.datasetVersion else {
            result.upToDate = true
            return result
        }
        for entry in library.exercises {
            var fresh = entry.exercise
            guard let existing = try Exercise.fetchOne(db, key: fresh.id) else {
                try fresh.insert(db)
                result.inserted += 1
                continue
            }
            if existing.isCustom || existing.userEdited {
                result.keptUserEdits += 1
                continue
            }
            fresh.archived = existing.archived
            if fresh != existing {
                try fresh.update(db)
                result.updated += 1
            }
        }
        try setMeta(ExerciseSeeding.versionKey, library.datasetVersion, db)
        return result
    }
}
