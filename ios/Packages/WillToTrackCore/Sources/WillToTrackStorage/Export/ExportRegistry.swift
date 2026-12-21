import Foundation

/// One exported column. `source` is the SQL expression for SQLite datasets (defaults to `name`).
public struct ExportColumn: Sendable, Hashable {
    public enum Kind: String, Sendable {
        case text, integer, real, boolean, timestamp, date, list, json
    }

    public var name: String
    public var kind: Kind
    /// Unit in human terms ("kg", "bpm", "s"); nil for ids, names and other unitless values.
    public var unit: String?
    public var description: String
    public var source: String?

    public init(_ name: String, _ kind: Kind, unit: String? = nil, _ description: String,
                source: String? = nil) {
        self.name = name
        self.kind = kind
        self.unit = unit
        self.description = description
        self.source = source
    }

    var sql: String { source ?? name }
}

/// One exported file. SQLite datasets carry their query; HealthKit ones are filled by the app.
public struct ExportDatasetSpec: Sendable, Hashable, Identifiable {
    public enum Group: String, CaseIterable, Sendable {
        case strength = "Strength"
        case computed = "Computed metrics"
        case journal = "Journal"
        case app = "App data"
        case health = "Apple Health"
    }

    /// File name without extension.
    public var id: String
    public var title: String
    public var description: String
    public var group: Group
    public var columns: [ExportColumn]
    /// `FROM …` clause (SQLite datasets only).
    public var from: String?
    /// Column the date range filters on, and whether it is a timestamp or a local date.
    public var dateFilter: (column: String, isDate: Bool)?
    public var orderBy: String?
    /// The SQLite table this dataset mirrors one-to-one (schema test checks every column).
    public var table: String?
    /// Holds values our algorithms computed (manifest lists their algo_version).
    public var isComputed = false

    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }

    public var isSQLite: Bool { from != nil }
}

/// Every dataset the export can write. README.md is generated from this, so every column must
/// have a description (a test enforces it, and that every SQLite column is covered).
public enum ExportRegistry {
    public static var all: [ExportDatasetSpec] { sqlite + health }

    public static func spec(_ id: String) -> ExportDatasetSpec? { all.first { $0.id == id } }

    // MARK: Shared column helpers

    private static let id = ExportColumn("id", .text, "Unique id (UUID, or `<source>:<source_id>` for library exercises).")
    private static func position(_ what: String) -> ExportColumn {
        ExportColumn("position", .integer, "0-based order of this \(what).")
    }
    private static func timestamp(_ name: String, _ text: String, source: String? = nil) -> ExportColumn {
        ExportColumn(name, .timestamp, text, source: source)
    }

    // MARK: SQLite

    public static let setsWithExercise = ExportDatasetSpec(
        id: "sets_with_exercise", title: "Sets with exercise (joined)",
        description: "Every logged set joined with its workout and exercise — the easiest file to analyse.",
        group: .strength,
        columns: [
            ExportColumn("set_id", .text, "Set id.", source: "l.id"),
            ExportColumn("session_id", .text, "Workout id.", source: "s.id"),
            ExportColumn("session_date", .date, "Local date the workout started.", source: "s.started_at"),
            timestamp("session_started_at", "When the workout started.", source: "s.started_at"),
            ExportColumn("session_name", .text, "Workout name (routine name, if started from one).", source: "s.name"),
            ExportColumn("exercise_order", .integer, "1-based order of the exercise in the workout.", source: "se.position + 1"),
            ExportColumn("exercise_id", .text, "Exercise id.", source: "x.id"),
            ExportColumn("exercise_name", .text, "Exercise name.", source: "x.name"),
            ExportColumn("equipment", .text, "Equipment (barbell, dumbbell, …).", source: "x.equipment"),
            ExportColumn("primary_muscles", .list, "Primary muscles (20-muscle taxonomy, DATA_MODEL.md).", source: "x.primary_muscles"),
            ExportColumn("secondary_muscles", .list, "Secondary muscles.", source: "x.secondary_muscles"),
            ExportColumn("tracking", .text, "weight_reps, duration or assisted.", source: "se.tracking"),
            ExportColumn("set_number", .integer, "1-based set number within the exercise (warm-ups included).", source: "l.position + 1"),
            ExportColumn("set_type", .text, "warmup, working, drop or failure.", source: "l.set_type"),
            ExportColumn("weight_kg", .real, unit: "kg", "Load; negative = assistance (assisted exercises).", source: "l.weight_kg"),
            ExportColumn("reps", .integer, unit: "reps", "Repetitions.", source: "l.reps"),
            ExportColumn("duration_s", .real, unit: "s", "Hold time (timed exercises).", source: "l.duration_seconds"),
            ExportColumn("rpe", .real, unit: "RPE 6–10", "Per-set RPE, RIR-based scale (Zourdos 2016). Not the session CR-10.", source: "l.rpe"),
            ExportColumn("rir", .integer, unit: "reps", "Reps in reserve.", source: "l.rir"),
            ExportColumn("volume_kg", .real, unit: "kg", "weight_kg × reps for completed non-warm-up sets with positive weight; empty otherwise.",
                         source: "CASE WHEN l.ended_at IS NOT NULL AND l.set_type != 'warmup' AND l.weight_kg > 0 AND l.reps IS NOT NULL THEN l.weight_kg * l.reps END"),
            ExportColumn("completed", .boolean, "true if the set was ticked (✓).", source: "l.ended_at IS NOT NULL"),
            timestamp("started_at", "Set start (only if \"Start set\" was tapped; never guessed).", source: "l.started_at"),
            timestamp("ended_at", "Set completion (the ✓ tap).", source: "l.ended_at"),
            ExportColumn("notes", .text, "Set notes.", source: "l.notes"),
        ],
        from: """
            FROM set_log l JOIN workout_session s ON s.id = l.session_id
            JOIN session_exercise se ON se.id = l.session_exercise_id
            JOIN exercise x ON x.id = l.exercise_id
            """,
        dateFilter: ("s.started_at", false), orderBy: "s.started_at, se.position, l.position")

    public static let sqlite: [ExportDatasetSpec] = [
        setsWithExercise,
        ExportDatasetSpec(
            id: "workout_session", title: "Workouts", description: "One row per workout.",
            group: .strength,
            columns: [
                id,
                ExportColumn("name", .text, "Workout name."),
                timestamp("started_at", "When the workout started."),
                timestamp("ended_at", "When it was finished; empty = still in progress."),
                ExportColumn("time_zone", .text, "Time zone where the workout was logged (IANA id)."),
                ExportColumn("routine_id", .text, "Routine it was started from, if any."),
                ExportColumn("session_rpe_cr10", .real, unit: "CR-10 (0–10)", "Session RPE, Foster's modified CR-10 scale.", source: "session_rpe"),
                ExportColumn("hk_workout_uuid", .text, "Linked Apple Health workout, if any."),
                ExportColumn("notes", .text, "Workout notes."),
                timestamp("rest_ends_at", "When the running rest timer ends (in-progress workouts only)."),
                ExportColumn("source", .text, "phone or watch (logged on Apple Watch)."),
            ],
            from: "FROM workout_session", dateFilter: ("started_at", false), orderBy: "started_at",
            table: "workout_session"),
        ExportDatasetSpec(
            id: "watch_workout_sync", title: "Watch sync", description: "Latest Watch revision stored for each Watch workout (sync bookkeeping).",
            group: .strength,
            columns: [
                ExportColumn("session_id", .text, "Workout id (made on the Watch)."),
                ExportColumn("revision", .integer, "Highest revision received; older transfers are ignored."),
                timestamp("received_at", "When it arrived."),
            ],
            from: "FROM watch_workout_sync", orderBy: "received_at", table: "watch_workout_sync"),
        ExportDatasetSpec(
            id: "session_exercise", title: "Workout exercises", description: "The exercises in each workout, in order.",
            group: .strength,
            columns: [
                id,
                ExportColumn("session_id", .text, "Workout id."),
                ExportColumn("exercise_id", .text, "Exercise id."),
                position("exercise in its workout"),
                ExportColumn("tracking", .text, "weight_reps, duration or assisted."),
                ExportColumn("rest_s", .integer, unit: "s", "Rest override after each set; empty = routine/global default.", source: "rest_seconds"),
                ExportColumn("superset_group", .integer, "Exercises with the same number form a superset."),
                ExportColumn("notes", .text, "Notes for this exercise in this workout."),
                ExportColumn("target_rep_min", .integer, unit: "reps", "Target rep range minimum (from the routine)."),
                ExportColumn("target_rep_max", .integer, unit: "reps", "Target rep range maximum (from the routine)."),
                ExportColumn("target_hold_s", .integer, unit: "s", "Target hold (timed exercises, from the routine).", source: "target_hold_seconds"),
            ],
            from: "FROM session_exercise",
            dateFilter: ("(SELECT started_at FROM workout_session WHERE workout_session.id = session_id)", false),
            orderBy: "session_id, position", table: "session_exercise"),
        ExportDatasetSpec(
            id: "set_log", title: "Sets (raw)", description: "Every set exactly as stored.",
            group: .strength,
            columns: [
                id,
                ExportColumn("session_id", .text, "Workout id."),
                ExportColumn("session_exercise_id", .text, "Workout-exercise id."),
                ExportColumn("exercise_id", .text, "Exercise id."),
                position("set within its exercise"),
                ExportColumn("set_type", .text, "warmup, working, drop or failure."),
                ExportColumn("reps", .integer, unit: "reps", "Repetitions."),
                ExportColumn("weight_kg", .real, unit: "kg", "Load; negative = assistance."),
                ExportColumn("duration_s", .real, unit: "s", "Hold time.", source: "duration_seconds"),
                ExportColumn("rpe", .real, unit: "RPE 6–10", "Per-set RPE (RIR-based)."),
                ExportColumn("rir", .integer, unit: "reps", "Reps in reserve."),
                timestamp("started_at", "Set start (only if tapped; never guessed)."),
                timestamp("ended_at", "Set completion (✓); empty = not completed."),
                ExportColumn("notes", .text, "Set notes."),
            ],
            from: "FROM set_log",
            dateFilter: ("(SELECT started_at FROM workout_session WHERE workout_session.id = session_id)", false),
            orderBy: "session_id, session_exercise_id, position", table: "set_log"),
        ExportDatasetSpec(
            id: "routine", title: "Routines", description: "Saved workout plans.",
            group: .strength,
            columns: [
                id,
                ExportColumn("name", .text, "Routine name."),
                ExportColumn("notes", .text, "Routine notes."),
                ExportColumn("rest_s", .integer, unit: "s", "Default rest for this routine.", source: "rest_seconds"),
                position("routine in My Routines"),
                timestamp("created_at", "Created."),
                timestamp("updated_at", "Last edited."),
            ],
            from: "FROM routine", orderBy: "position", table: "routine"),
        ExportDatasetSpec(
            id: "routine_item", title: "Routine exercises", description: "Exercises and targets in each routine.",
            group: .strength,
            columns: [
                id,
                ExportColumn("routine_id", .text, "Routine id."),
                ExportColumn("exercise_id", .text, "Exercise id."),
                position("exercise in its routine"),
                ExportColumn("target_sets", .integer, unit: "sets", "Target number of working sets."),
                ExportColumn("rep_min", .integer, unit: "reps", "Target rep range minimum."),
                ExportColumn("rep_max", .integer, unit: "reps", "Target rep range maximum."),
                ExportColumn("hold_s", .integer, unit: "s", "Target hold (timed exercises).", source: "hold_seconds"),
                ExportColumn("rest_s", .integer, unit: "s", "Rest override.", source: "rest_seconds"),
                ExportColumn("tracking", .text, "weight_reps, duration or assisted; empty = suggested."),
                ExportColumn("superset_group", .integer, "Superset group number."),
                ExportColumn("notes", .text, "Notes."),
            ],
            from: "FROM routine_item", orderBy: "routine_id, position", table: "routine_item"),
        ExportDatasetSpec(
            id: "exercise", title: "Exercise library", description: "All exercises (library + my custom ones).",
            group: .strength,
            columns: [
                id,
                ExportColumn("name", .text, "Exercise name."),
                ExportColumn("aliases", .list, "Other common names."),
                ExportColumn("category", .text, "strength, olympic, strongman, plyometrics, stretching or cardio."),
                ExportColumn("equipment", .text, "Equipment."),
                ExportColumn("primary_muscles", .list, "Primary muscles (20-muscle taxonomy)."),
                ExportColumn("secondary_muscles", .list, "Secondary muscles."),
                ExportColumn("level", .text, "beginner, intermediate or expert (free-exercise-db)."),
                ExportColumn("mechanic", .text, "compound or isolation (free-exercise-db)."),
                ExportColumn("force", .text, "push, pull or static (free-exercise-db)."),
                ExportColumn("instructions", .list, "Step-by-step instructions."),
                ExportColumn("demo_kind", .text, "dataset_gif, dataset_frames, alias, user_video or none."),
                ExportColumn("demo_files", .list, "Bundled media file names."),
                ExportColumn("demo_ref", .text, "Alias target exercise id or user video path."),
                ExportColumn("thumbnail", .text, "Thumbnail file name."),
                ExportColumn("attribution", .text, "Copyright notice for the demo media."),
                ExportColumn("source", .text, "hasaneyldrm, free-exercise-db, willtotrack or custom."),
                ExportColumn("source_id", .text, "Id in the source dataset."),
                ExportColumn("is_custom", .boolean, "true for exercises I created."),
                ExportColumn("user_edited", .boolean, "true if I edited a library exercise."),
                ExportColumn("archived", .boolean, "true if hidden from the library."),
            ],
            from: "FROM exercise", orderBy: "name", table: "exercise"),
        ExportDatasetSpec(
            id: "set_metrics", title: "Per-set heart-rate metrics", description: "Computed per-set HR cost (Phase 6).",
            group: .computed,
            columns: [
                ExportColumn("set_id", .text, "Set id."),
                ExportColumn("hr_rise_bpm", .real, unit: "bpm", "Heart-rate rise during the set.", source: "hr_rise"),
                ExportColumn("hr_cost_hrr_min", .real, unit: "HRR·min", "Cardio cost: ∫ max(0, %HRR − baseline %HRR) dt over the set window.", source: "hr_cost"),
                ExportColumn("hrr60_bpm", .real, unit: "bpm", "Heart-rate recovery 60 s after the set.", source: "hrr60"),
                ExportColumn("drift_ratio", .real, unit: "ratio", "Cost ÷ cost of the first identical set (same exercise, kg, reps).", source: "drift"),
                timestamp("computed_at", "When these values were computed."),
                ExportColumn("algo_version", .integer, "Algorithm version that computed this row."),
                ExportColumn("baseline_bpm", .real, unit: "bpm", "Mean HR in the 30 s before the set."),
                ExportColumn("peak_bpm", .real, unit: "bpm", "Peak HR in the set window."),
                ExportColumn("samples", .integer, unit: "samples", "HR samples in the set window."),
                ExportColumn("quality", .text, "Empty = ok; else why there are no numbers: no_start, sparse_hr, no_baseline, hr_spike."),
            ],
            from: "FROM set_metrics",
            dateFilter: ("(SELECT ended_at FROM set_log WHERE set_log.id = set_id)", false),
            orderBy: "set_id", table: "set_metrics", isComputed: true),
        ExportDatasetSpec(
            id: "session_metrics", title: "Workout loads", description: "Computed per-workout HR-TRIMP and sRPE load (Phase 6).",
            group: .computed,
            columns: [
                ExportColumn("session_id", .text, "Workout id."),
                ExportColumn("hk_workout_uuid", .text, "Apple Health workout whose HR was used."),
                ExportColumn("hr_trimp_au", .real, unit: "AU", "Banister TRIMP over the Apple workout's HR.", source: "hr_trimp"),
                ExportColumn("hr_minutes", .real, unit: "min", "Minutes of usable HR (gaps > 120 s dropped)."),
                ExportColumn("hr_coverage", .real, unit: "fraction", "hr_minutes ÷ workout minutes (< 0.5 = insufficient HR)."),
                ExportColumn("srpe_load_au", .real, unit: "AU", "Foster sRPE load = session CR-10 × minutes (not added to strain).", source: "srpe_load"),
                ExportColumn("hr_rest_bpm", .real, unit: "bpm", "Resting HR used (7-day median)."),
                ExportColumn("hr_max_bpm", .real, unit: "bpm", "HRmax used."),
                ExportColumn("hr_max_source", .text, "observed (spike-filtered) or tanaka (age-predicted)."),
                ExportColumn("sex", .text, "Banister constants used (male / female)."),
                timestamp("computed_at", "When these values were computed."),
                ExportColumn("algo_version", .integer, "Algorithm version that computed this row."),
            ],
            from: "FROM session_metrics",
            dateFilter: ("(SELECT started_at FROM workout_session WHERE workout_session.id = session_id)", false),
            orderBy: "session_id", table: "session_metrics", isComputed: true),
        ExportDatasetSpec(
            id: "daily_metrics", title: "Daily metrics", description: "Computed daily recovery, strain and load (Phase 5).",
            group: .computed,
            columns: [
                ExportColumn("date", .date, "Local calendar date."),
                ExportColumn("rhr_bpm", .real, unit: "bpm", "Resting heart rate.", source: "rhr"),
                ExportColumn("rhr_baseline_bpm", .real, unit: "bpm", "Resting HR baseline.", source: "rhr_baseline"),
                ExportColumn("hrv_ln_ms", .real, unit: "ln(ms)", "Natural log of nightly HRV SDNN.", source: "hrv_ln"),
                ExportColumn("hrv_baseline_ln_ms", .real, unit: "ln(ms)", "HRV baseline (60-day mean of ln SDNN).", source: "hrv_baseline"),
                ExportColumn("hrv_baseline_sd_ln_ms", .real, unit: "ln(ms)", "HRV baseline standard deviation.", source: "hrv_baseline_sd"),
                ExportColumn("strain_trimp_au", .real, unit: "AU", "Daily strain = Σ workout Banister TRIMP.", source: "strain"),
                ExportColumn("srpe_load_au", .real, unit: "AU", "Session RPE load (CR-10 × minutes).", source: "srpe_load"),
                ExportColumn("fitness_au", .real, unit: "AU", "Fitness (42-day EWMA of TRIMP).", source: "fitness"),
                ExportColumn("fatigue_au", .real, unit: "AU", "Fatigue (7-day EWMA of TRIMP).", source: "fatigue"),
                ExportColumn("form_au", .real, unit: "AU", "Form = yesterday's fitness − fatigue.", source: "form"),
                ExportColumn("recovery_pct", .real, unit: "%", "Recovery score 0–100.", source: "recovery"),
                ExportColumn("recovery_components", .json, "Each recovery input, its z-score and weight (JSON)."),
                ExportColumn("sleep_min", .real, unit: "min", "Sleep duration.", source: "sleep_minutes"),
                timestamp("computed_at", "When these values were computed."),
                ExportColumn("algo_version", .integer, "Algorithm version that computed this row."),
                ExportColumn("rhr_baseline_sd_bpm", .real, unit: "bpm", "Resting HR baseline SD (previous 60 days).", source: "rhr_baseline_sd"),
                ExportColumn("hrv_rolling_ln_ms", .real, unit: "ln(ms)", "7-day mean of nightly ln SDNN.", source: "hrv_rolling"),
                ExportColumn("hrv_lower_ln_ms", .real, unit: "ln(ms)", "Normal range low edge (baseline − 0.5 SD).", source: "hrv_lower"),
                ExportColumn("hrv_upper_ln_ms", .real, unit: "ln(ms)", "Normal range high edge (baseline + 0.5 SD).", source: "hrv_upper"),
                ExportColumn("hrv_flag", .integer, "−1 below the normal range, +1 above, 0 inside or unknown."),
                ExportColumn("sleep_baseline_min", .real, unit: "min", "Sleep baseline (previous 60 nights mean).", source: "sleep_baseline"),
                ExportColumn("sleep_baseline_sd_min", .real, unit: "min", "Sleep baseline SD.", source: "sleep_baseline_sd"),
                ExportColumn("recovery_calibrating_nights", .integer, unit: "nights", "HRV nights still needed before recovery is scored (0 = scored).", source: "recovery_calibrating"),
                ExportColumn("strain_score", .real, unit: "0–100", "Strain score: 100·ln(1+load)/ln(1+90-day P95), capped (§1b)."),
                ExportColumn("strain_reference_au", .real, unit: "AU", "P95 of the previous 90 days' training loads.", source: "strain_reference"),
                ExportColumn("strain_calibrating_days", .integer, unit: "days", "Training days still needed before strain is scored.", source: "strain_calibrating"),
                ExportColumn("sleep_need_min", .real, unit: "min", "Sleep need = max(7 h, 60-night median) (§4b).", source: "sleep_need"),
                ExportColumn("sleep_score_pct", .real, unit: "%", "Sleep as % of need.", source: "sleep_score"),
                ExportColumn("sleep_calibrating_nights", .integer, unit: "nights", "Nights still needed before sleep need is known.", source: "sleep_calibrating"),
            ],
            from: "FROM daily_metrics", dateFilter: ("date", true), orderBy: "date",
            table: "daily_metrics", isComputed: true),
        ExportDatasetSpec(
            id: "workout_load", title: "Workout loads (strain)", description: "Each workout's contribution to daily strain (Phase 5).",
            group: .computed,
            columns: [
                ExportColumn("id", .text, "HealthKit workout UUID, or session:<id> for an app workout without one."),
                ExportColumn("date", .date, "Local date the workout started."),
                timestamp("start", "Workout start."),
                timestamp("end", "Workout end."),
                ExportColumn("activity", .text, "Activity type."),
                ExportColumn("source", .text, "hr (Banister TRIMP from Watch HR), srpe (k·sRPE fallback), none (counted as 0) or overlap (same session as another workout, counted once)."),
                ExportColumn("load_au", .real, unit: "AU", "Load added to the day's strain (TRIMP units).", source: "load"),
                ExportColumn("hr_coverage", .real, unit: "fraction", "Minutes of usable HR ÷ workout minutes."),
                ExportColumn("session_id", .text, "App workout id, if any."),
                timestamp("computed_at", "When this was computed."),
                ExportColumn("algo_version", .integer, "Algorithm version."),
            ],
            from: "FROM workout_load", dateFilter: ("date", true), orderBy: "start",
            table: "workout_load", isComputed: true),
        ExportDatasetSpec(
            id: "personal_record", title: "Personal records", description: "PRs per exercise (ALGORITHMS §9b): a session's best that beat everything before it. Recomputed from the sets after every change.",
            group: .computed,
            columns: [
                ExportColumn("id", .text, "session|exercise|kind|weight."),
                ExportColumn("exercise_id", .text, "Exercise."),
                ExportColumn("session_id", .text, "Workout where it happened."),
                ExportColumn("set_id", .text, "The set that achieved it."),
                ExportColumn("kind", .text, "heaviest_weight, e1rm, reps_at_weight, set_volume, longest_hold or session_volume."),
                ExportColumn("weight_kg", .real, unit: "kg", "reps_at_weight: the weight."),
                ExportColumn("value", .real, unit: "kg / reps / s", "New best (kg, kg (e1RM, Epley), reps, kg × reps or seconds by kind)."),
                ExportColumn("previous_value", .real, unit: "kg / reps / s", "Best before this workout."),
                timestamp("achieved_at", "When the set was completed."),
                ExportColumn("algo_version", .integer, "Algorithm version."),
            ],
            from: "FROM personal_record", dateFilter: ("achieved_at", false), orderBy: "achieved_at",
            table: "personal_record", isComputed: true),
        ExportDatasetSpec(
            id: "award", title: "Trophies", description: "Milestones reached (ALGORITHMS §9c [OUR DESIGN]).",
            group: .computed,
            columns: [
                ExportColumn("id", .text, "Trophy id, e.g. sessions_10, streak_4, volume_100000, bw_bench_1.0."),
                ExportColumn("kind", .text, "first_workout, sessions, streak, volume or bodyweight."),
                ExportColumn("title", .text, "Name shown."),
                ExportColumn("detail", .text, "What it takes."),
                ExportColumn("value", .real, "Count, kg or × bodyweight when reached."),
                timestamp("achieved_at", "When it was reached."),
                ExportColumn("session_id", .text, "Workout that reached it."),
                ExportColumn("algo_version", .integer, "Algorithm version."),
            ],
            from: "FROM award", dateFilter: ("achieved_at", false), orderBy: "achieved_at",
            table: "award", isComputed: true),
        ExportDatasetSpec(
            id: "cardio_session", title: "Cardio workouts", description: "Analysis of each Apple Health cardio workout (Phase 7, ALGORITHMS §11). Display-only: strain comes from workout_load.",
            group: .computed,
            columns: [
                ExportColumn("id", .text, "Apple Health workout UUID."),
                ExportColumn("template_id", .text, "My cardio plan it ran, if any."),
                ExportColumn("plan_name", .text, "Plan name as sent to the Watch."),
                timestamp("start", "Workout start."),
                timestamp("end", "Workout end."),
                ExportColumn("activity", .text, "Activity type."),
                ExportColumn("duration_s", .real, unit: "s", "Active time (pauses excluded)."),
                ExportColumn("distance_m", .real, unit: "m", "Distance."),
                ExportColumn("avg_hr_bpm", .real, unit: "bpm", "Time-weighted mean HR.", source: "avg_hr"),
                ExportColumn("max_hr_bpm", .real, unit: "bpm", "Highest HR sample.", source: "max_hr"),
                ExportColumn("hr_rest_bpm", .real, unit: "bpm", "HRrest used (7-day median)."),
                ExportColumn("hr_max_bpm", .real, unit: "bpm", "HRmax used."),
                ExportColumn("zone_source", .text, "karvonen (computed) or custom (my override)."),
                ExportColumn("zone1_bpm", .real, unit: "bpm", "Zone 1 lower edge."),
                ExportColumn("zone2_bpm", .real, unit: "bpm", "Zone 2 lower edge."),
                ExportColumn("zone3_bpm", .real, unit: "bpm", "Zone 3 lower edge."),
                ExportColumn("zone4_bpm", .real, unit: "bpm", "Zone 4 lower edge."),
                ExportColumn("zone5_bpm", .real, unit: "bpm", "Zone 5 lower edge."),
                ExportColumn("below_zone_s", .real, unit: "s", "Time below zone 1."),
                ExportColumn("zone1_s", .real, unit: "s", "Time in zone 1."),
                ExportColumn("zone2_s", .real, unit: "s", "Time in zone 2."),
                ExportColumn("zone3_s", .real, unit: "s", "Time in zone 3."),
                ExportColumn("zone4_s", .real, unit: "s", "Time in zone 4."),
                ExportColumn("zone5_s", .real, unit: "s", "Time in zone 5."),
                ExportColumn("banister_trimp_au", .real, unit: "AU", "Banister TRIMP (§1).", source: "banister_trimp"),
                ExportColumn("edwards_trimp_au", .real, unit: "AU", "Edwards TRIMP (§1).", source: "edwards_trimp"),
                ExportColumn("hr_coverage", .real, unit: "fraction", "Minutes of usable HR ÷ workout minutes."),
                ExportColumn("hrr60_bpm", .real, unit: "bpm", "Heart rate recovery after 1 min.", source: "hrr60"),
                ExportColumn("hrr60_source", .text, "apple (Cardio Recovery) or samples (§6 hrr60)."),
                ExportColumn("alignment", .text, "plan (interval steps rebuilt from the plan) or none."),
                timestamp("computed_at", "When this was computed."),
                ExportColumn("algo_version", .integer, "Algorithm version."),
            ],
            from: "FROM cardio_session", dateFilter: ("start", false), orderBy: "start",
            table: "cardio_session", isComputed: true),
        ExportDatasetSpec(
            id: "cardio_step", title: "Cardio intervals", description: "Each planned step of an analysed cardio workout and whether I hit its target (§11).",
            group: .computed,
            columns: [
                ExportColumn("session_id", .text, "cardio_session id."),
                ExportColumn("position", .integer, "Step number in the order the Watch ran it (0-based)."),
                ExportColumn("kind", .text, "warmup, work, recovery or cooldown."),
                ExportColumn("block", .integer, "Interval block (0-based), empty for warm-up/cool-down."),
                ExportColumn("iteration", .integer, "Repeat number within the block (1-based)."),
                ExportColumn("goal", .text, "Planned goal (time / distance / open)."),
                ExportColumn("target", .text, "Planned target (HR bpm range or pace), if any."),
                ExportColumn("start_s", .real, unit: "s", "Step start, seconds from workout start (rebuilt from the plan)."),
                ExportColumn("end_s", .real, unit: "s", "Step end."),
                ExportColumn("mean_hr_bpm", .real, unit: "bpm", "Mean HR over the scored window.", source: "mean_hr"),
                ExportColumn("in_fraction", .real, unit: "fraction", "Share of scored HR time inside the target."),
                ExportColumn("below_fraction", .real, unit: "fraction", "Share below the target."),
                ExportColumn("above_fraction", .real, unit: "fraction", "Share above the target."),
                ExportColumn("distance_m", .real, unit: "m", "Distance covered in the step."),
                ExportColumn("pace_s_per_km", .real, unit: "s/km", "Mean pace over the step."),
                ExportColumn("hit", .boolean, "Target hit (empty = no target or not enough data)."),
            ],
            from: "FROM cardio_step",
            dateFilter: ("(SELECT start FROM cardio_session WHERE cardio_session.id = session_id)", false),
            orderBy: "session_id, position", table: "cardio_step", isComputed: true),
        ExportDatasetSpec(
            id: "cardio_split", title: "Cardio splits", description: "Per-km splits of analysed cardio workouts (pauses excluded).",
            group: .computed,
            columns: [
                ExportColumn("session_id", .text, "cardio_session id."),
                ExportColumn("position", .integer, "Split number (1-based); the last may be partial."),
                ExportColumn("distance_m", .real, unit: "m", "Split distance."),
                ExportColumn("seconds", .real, unit: "s", "Split time."),
            ],
            from: "FROM cardio_split",
            dateFilter: ("(SELECT start FROM cardio_session WHERE cardio_session.id = session_id)", false),
            orderBy: "session_id, position", table: "cardio_split", isComputed: true),
        ExportDatasetSpec(
            id: "journal_item", title: "Journal items", description: "The habits/questions I track.",
            group: .journal,
            columns: [
                id,
                ExportColumn("name", .text, "Item name."),
                ExportColumn("kind", .text, "bool, time, amount, rating or note."),
                ExportColumn("unit", .text, "Unit for amount items."),
                ExportColumn("active", .boolean, "Shown in the daily check-in (false = archived; history kept)."),
                position("item in the check-in"),
                ExportColumn("key", .text, "Stable name of built-in items (e.g. creatine); empty for mine."),
                ExportColumn("insight_threshold", .real, unit: "min after midnight / item unit / rating",
                             "Insights yes/no split: time items = minutes after midnight (yes at/after), amount = yes above, rating = yes at/above."),
                ExportColumn("insights_enabled", .boolean, "Included in Insights (creatine never is)."),
                ExportColumn("health_source", .text, "Apple Health pre-fill: caffeine_time, alcohol_drinks, water_ml or mindful_minutes."),
                timestamp("created_at", "When the item was added (consistency is counted from here)."),
                ExportColumn("on_watch", .boolean, "Yes/no items: offered on the Apple Watch."),
            ],
            from: "FROM journal_item", orderBy: "position", table: "journal_item"),
        ExportDatasetSpec(
            id: "journal_entry", title: "Journal entries", description: "One answer per item per day.",
            group: .journal,
            columns: [
                ExportColumn("date", .date, "Local calendar date."),
                ExportColumn("item_id", .text, "Journal item id."),
                ExportColumn("value_bool", .boolean, "Yes/no answer."),
                ExportColumn("value_time", .text, "Time answer (HH:MM)."),
                ExportColumn("value_num", .real, unit: "item unit", "Numeric answer, in the item's unit."),
                ExportColumn("value_text", .text, "Note answer."),
                ExportColumn("source", .text, "manual (entered by me) or health (pre-filled from Apple Health)."),
                timestamp("updated_at", "Last changed."),
            ],
            from: "FROM journal_entry", dateFilter: ("date", true), orderBy: "date, item_id",
            table: "journal_entry"),
        ExportDatasetSpec(
            id: "cardio_template", title: "Cardio templates", description: "Saved structured cardio workouts (Phase 7).",
            group: .app,
            columns: [
                id,
                ExportColumn("name", .text, "Template name."),
                ExportColumn("structure", .json, "Intervals and targets (JSON)."),
                timestamp("created_at", "Created."),
                timestamp("updated_at", "Last edited."),
            ],
            from: "FROM cardio_template", orderBy: "name", table: "cardio_template"),
        ExportDatasetSpec(
            id: "app_meta", title: "App settings", description: "Small settings (default rest, library version).",
            group: .app,
            columns: [
                ExportColumn("key", .text, "Setting name."),
                ExportColumn("value", .text, "Setting value."),
            ],
            from: "FROM app_meta", orderBy: "key", table: "app_meta"),
    ]

    // MARK: Apple Health (rows written by the iOS app's HealthKit exporter)

    private static func quantity(_ id: String, _ title: String, value: String, unit: String,
                                 _ meaning: String) -> ExportDatasetSpec {
        ExportDatasetSpec(
            id: id, title: title, description: "Apple Health samples: \(meaning)", group: .health,
            columns: [
                ExportColumn("uuid", .text, "HealthKit sample UUID."),
                timestamp("start", "Sample start."),
                timestamp("end", "Sample end (same as start for instant readings)."),
                ExportColumn(value, .real, unit: unit, meaning),
                ExportColumn("source_name", .text, "App or device that recorded it."),
                ExportColumn("device_name", .text, "Device model name (e.g. Apple Watch), if known."),
            ],
            dateFilter: ("start", false))
    }

    public static let health: [ExportDatasetSpec] = [
        quantity("health_heart_rate", "Heart rate", value: "hr_bpm", unit: "bpm", "Heart rate."),
        quantity("health_resting_heart_rate", "Resting heart rate", value: "resting_hr_bpm", unit: "bpm", "Apple's daily resting heart rate."),
        quantity("health_hrv_sdnn", "HRV (SDNN)", value: "hrv_sdnn_ms", unit: "ms", "Heart-rate variability, SDNN."),
        quantity("health_hr_recovery", "Heart-rate recovery", value: "hr_recovery_bpm", unit: "bpm", "Heart-rate drop 1 minute after a workout (Apple)."),
        quantity("health_vo2max", "VO2 max", value: "vo2max_ml_kg_min", unit: "mL/kg/min", "Apple's VO2 max estimate."),
        quantity("health_walking_heart_rate", "Walking heart rate", value: "walking_hr_bpm", unit: "bpm", "Walking heart-rate average."),
        quantity("health_respiratory_rate", "Respiratory rate", value: "respiratory_rate_brpm", unit: "breaths/min", "Respiratory rate."),
        quantity("health_oxygen_saturation", "Blood oxygen", value: "spo2_pct", unit: "%", "Blood oxygen saturation."),
        quantity("health_steps", "Steps", value: "steps_count", unit: "steps", "Step count over the sample interval."),
        quantity("health_active_energy", "Active energy", value: "active_energy_kcal", unit: "kcal", "Active energy burned."),
        quantity("health_body_mass", "Body weight", value: "body_mass_kg", unit: "kg", "Body mass."),
        quantity("health_caffeine", "Caffeine", value: "caffeine_mg", unit: "mg", "Caffeine logged."),
        quantity("health_water", "Water", value: "water_ml", unit: "mL", "Water logged."),
        quantity("health_alcohol", "Alcohol", value: "alcoholic_drinks_count", unit: "drinks", "Alcoholic drinks logged."),
        ExportDatasetSpec(
            id: "health_sleep", title: "Sleep stages", description: "Apple Health sleep analysis segments.",
            group: .health,
            columns: [
                ExportColumn("uuid", .text, "HealthKit sample UUID."),
                timestamp("start", "Segment start."),
                timestamp("end", "Segment end."),
                ExportColumn("duration_s", .real, unit: "s", "Segment length."),
                ExportColumn("stage", .text, "in_bed, asleep_unspecified, awake, asleep_core, asleep_deep or asleep_rem."),
                ExportColumn("source_name", .text, "App or device that recorded it."),
                ExportColumn("device_name", .text, "Device model name, if known."),
            ],
            dateFilter: ("start", false)),
        ExportDatasetSpec(
            id: "health_mindful", title: "Mindful minutes", description: "Apple Health mindful sessions.",
            group: .health,
            columns: [
                ExportColumn("uuid", .text, "HealthKit sample UUID."),
                timestamp("start", "Session start."),
                timestamp("end", "Session end."),
                ExportColumn("duration_s", .real, unit: "s", "Session length."),
                ExportColumn("source_name", .text, "App that recorded it."),
            ],
            dateFilter: ("start", false)),
        ExportDatasetSpec(
            id: "health_workouts", title: "Apple Health workouts", description: "Workouts recorded by Apple Watch or other apps.",
            group: .health,
            columns: [
                ExportColumn("uuid", .text, "HealthKit workout UUID."),
                timestamp("start", "Workout start."),
                timestamp("end", "Workout end."),
                ExportColumn("duration_s", .real, unit: "s", "Duration."),
                ExportColumn("activity_type", .text, "Activity (e.g. traditional_strength_training, running)."),
                ExportColumn("activity_type_code", .integer, "HealthKit HKWorkoutActivityType raw value."),
                ExportColumn("active_energy_kcal", .real, unit: "kcal", "Active energy burned."),
                ExportColumn("distance_m", .real, unit: "m", "Distance (walking/running, cycling or swimming)."),
                ExportColumn("avg_hr_bpm", .real, unit: "bpm", "Average heart rate."),
                ExportColumn("max_hr_bpm", .real, unit: "bpm", "Maximum heart rate."),
                ExportColumn("source_name", .text, "App that recorded it."),
                ExportColumn("device_name", .text, "Device model name, if known."),
            ],
            dateFilter: ("start", false)),
        ExportDatasetSpec(
            id: "health_profile", title: "Health profile", description: "Characteristics from Apple Health (one row).",
            group: .health,
            columns: [
                ExportColumn("date_of_birth", .date, "Date of birth."),
                ExportColumn("biological_sex", .text, "female, male, other or not_set."),
            ]),
    ]

    /// Listed in the README so nothing is silently missing.
    public static let notExportedYet = [
        "Beat-to-beat heart-rate series (HKHeartbeatSeries) and workout GPS routes — planned.",
        "Exercise demo media (GIFs/photos): bundled files, © their owners; not part of your data.",
    ]
}
