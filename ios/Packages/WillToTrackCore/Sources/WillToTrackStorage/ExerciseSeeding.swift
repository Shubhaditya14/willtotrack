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
        var aliases: [String] = []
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
            enum Kind: String, Decodable, Sendable { case gif, frames, alias }
            var kind: Kind
            var files: [String]
            var ref: String?            // alias: the exercise whose demo is shown
            var thumbnail: String?
            var attribution: String?
        }

        enum CodingKeys: String, CodingKey {
            case id, source, name, aliases, category, equipment, level, mechanic, force
            case instructions, demo
            case sourceID = "source_id"
            case primaryMuscles = "primary_muscles"
            case secondaryMuscles = "secondary_muscles"
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            source = try c.decode(String.self, forKey: .source)
            sourceID = try c.decode(String.self, forKey: .sourceID)
            name = try c.decode(String.self, forKey: .name)
            aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
            category = try c.decode(ExerciseCategory.self, forKey: .category)
            equipment = try c.decode(Equipment.self, forKey: .equipment)
            primaryMuscles = try c.decode([Muscle].self, forKey: .primaryMuscles)
            secondaryMuscles = try c.decode([Muscle].self, forKey: .secondaryMuscles)
            level = try c.decodeIfPresent(String.self, forKey: .level)
            mechanic = try c.decodeIfPresent(String.self, forKey: .mechanic)
            force = try c.decodeIfPresent(String.self, forKey: .force)
            instructions = try c.decode([String].self, forKey: .instructions)
            demo = try c.decodeIfPresent(Demo.self, forKey: .demo)
        }

        init(id: String, source: String, sourceID: String, name: String, aliases: [String] = [],
             category: ExerciseCategory, equipment: Equipment, primaryMuscles: [Muscle],
             secondaryMuscles: [Muscle], level: String? = nil, mechanic: String? = nil,
             force: String? = nil, instructions: [String], demo: Demo?) {
            self.id = id
            self.source = source
            self.sourceID = sourceID
            self.name = name
            self.aliases = aliases
            self.category = category
            self.equipment = equipment
            self.primaryMuscles = primaryMuscles
            self.secondaryMuscles = secondaryMuscles
            self.level = level
            self.mechanic = mechanic
            self.force = force
            self.instructions = instructions
            self.demo = demo
        }

        var exercise: Exercise {
            let kind: DemoKind = switch demo?.kind {
            case .gif: .datasetGIF
            case .frames: .datasetFrames
            case .alias: .alias
            case nil: .none
            }
            return Exercise(
                id: id, name: name, aliases: aliases, category: category, equipment: equipment,
                primaryMuscles: primaryMuscles, secondaryMuscles: secondaryMuscles,
                level: level, mechanic: mechanic, force: force, instructions: instructions,
                demoKind: kind, demoFiles: demo?.files ?? [], demoRef: demo?.ref,
                thumbnail: demo?.thumbnail, attribution: demo?.attribution, source: source,
                sourceID: sourceID)
        }
    }

    public static func load(from url: URL) throws -> ExerciseLibraryFile {
        try JSONDecoder().decode(ExerciseLibraryFile.self, from: Data(contentsOf: url))
    }
}

public struct SeedResult: Equatable, Sendable {
    public var inserted = 0
    public var updated = 0
    /// Dataset rows no longer in the library (e.g. merged as duplicates) that were deleted.
    public var removed = 0
    /// Rows no longer in the library but used by a workout or routine: archived, not deleted.
    public var archivedStale = 0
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
    /// - other rows that disappeared from the library are deleted, or archived when a set or
    ///   routine references them (history must keep working).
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
        let bundled = Set(library.exercises.map(\.id))
        let stale = try String.fetchAll(
            db, sql: "SELECT id FROM exercise WHERE is_custom = 0 AND user_edited = 0"
        ).filter { !bundled.contains($0) }
        for id in stale {
            let referenced = try Bool.fetchOne(db, sql: """
                SELECT EXISTS (SELECT 1 FROM set_log WHERE exercise_id = ?)
                    OR EXISTS (SELECT 1 FROM routine_item WHERE exercise_id = ?)
                """, arguments: [id, id]) ?? false
            if referenced {
                try db.execute(sql: "UPDATE exercise SET archived = 1 WHERE id = ?", arguments: [id])
                result.archivedStale += 1
            } else {
                try Exercise.deleteOne(db, key: id)
                result.removed += 1
            }
        }
        try setMeta(ExerciseSeeding.versionKey, library.datasetVersion, db)
        return result
    }
}
