/// One row of the `exercise` table: a bundled dataset exercise or one I created.
///
/// Coding keys are the snake_case column names, so the same struct is used for the database and
/// for CSV/JSON export.
public struct Exercise: Codable, Hashable, Identifiable, Sendable {
    /// `<source>:<source_id>` for dataset rows (stable across reseeds), `custom:<UUID>` for mine.
    public var id: String
    public var name: String
    /// Other common names ("Nordic curl"); search matches these too.
    public var aliases: [String]
    public var category: ExerciseCategory
    public var equipment: Equipment
    public var primaryMuscles: [Muscle]
    public var secondaryMuscles: [Muscle]
    public var level: String?
    public var mechanic: String?
    public var force: String?
    public var instructions: [String]
    public var demoKind: DemoKind
    /// Bundled media file names (flat at the app bundle root).
    public var demoFiles: [String]
    /// Alias target id or user-video path, depending on `demoKind`.
    public var demoRef: String?
    public var thumbnail: String?
    /// Copyright notice that must be shown with the demo ("© Gym visual — …"), if any.
    public var attribution: String?
    /// "hasaneyldrm", "free-exercise-db" or "custom".
    public var source: String
    public var sourceID: String?
    public var isCustom: Bool
    /// Set when I edit a dataset exercise; reseeding never overwrites such rows.
    public var userEdited: Bool
    public var archived: Bool

    public init(
        id: String, name: String, aliases: [String] = [], category: ExerciseCategory = .strength,
        equipment: Equipment,
        primaryMuscles: [Muscle], secondaryMuscles: [Muscle] = [], level: String? = nil,
        mechanic: String? = nil, force: String? = nil, instructions: [String] = [],
        demoKind: DemoKind = .none, demoFiles: [String] = [], demoRef: String? = nil,
        thumbnail: String? = nil, attribution: String? = nil, source: String,
        sourceID: String? = nil, isCustom: Bool = false, userEdited: Bool = false,
        archived: Bool = false
    ) {
        self.id = id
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
        self.demoKind = demoKind
        self.demoFiles = demoFiles
        self.demoRef = demoRef
        self.thumbnail = thumbnail
        self.attribution = attribution
        self.source = source
        self.sourceID = sourceID
        self.isCustom = isCustom
        self.userEdited = userEdited
        self.archived = archived
    }

    public enum CodingKeys: String, CodingKey {
        case id, name, aliases, category, equipment, level, mechanic, force, instructions, thumbnail
        case attribution, source, archived
        case primaryMuscles = "primary_muscles"
        case secondaryMuscles = "secondary_muscles"
        case demoKind = "demo_kind"
        case demoFiles = "demo_files"
        case demoRef = "demo_ref"
        case sourceID = "source_id"
        case isCustom = "is_custom"
        case userEdited = "user_edited"
    }
}

/// Licence and credit for one bundled dataset (`attributions` in exercises.json).
public struct DatasetAttribution: Codable, Hashable, Sendable {
    public var source: String
    public var title: String
    public var url: String
    public var revision: String
    public var license: String
    public var licenseText: String?
    public var mediaNotice: String?

    public enum CodingKeys: String, CodingKey {
        case source, title, url, revision, license
        case licenseText = "license_text"
        case mediaNotice = "media_notice"
    }
}
