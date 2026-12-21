# DATA_MODEL.md

Claude: refine this when implementing Phase 1–2. Keep it in sync with GRDB migrations.

## HealthKit (read)
heartRate, restingHeartRate, heartRateVariabilitySDNN, heartRateRecoveryOneMinute,
vo2Max, walkingHeartRateAverage, respiratoryRate, oxygenSaturation, sleepAnalysis (stages),
stepCount, activeEnergyBurned, bodyMass, dietaryCaffeine, dietaryWater,
numberOfAlcoholicBeverages, mindfulSession, workouts (+ HR series, routes),
characteristics dateOfBirth + biologicalSex (HRmax / TRIMP constants, Phase 5).

All requested in one sheet by `HealthKitDataSource` (iOS app target); the iPhone writes nothing.
The Watch app (`WorkoutManager`) asks separately: share workouts, read heart rate + active energy. Other code uses the `HealthDataSource` protocol and plain values
(`HealthSample`, `SleepSegment`, `SleepNight`) from WillToTrackModels.

Today screen "last night": Apple Watch sleep-stage samples (source product type `Watch*`; iPhone
In-Bed samples ignored) from the 48 h before noon, grouped into sessions split by gaps > 3 h (as in
research `sleep_nights`); the session that ended most recently before noon today. Display rule only —
the metric day boundary is still OPEN (ALGORITHMS.md).

## HealthKit (write)
Watch strength logger (Phase 9): one `HKWorkout` (.traditionalStrengthTraining, indoor) per Watch
session via `HKWorkoutSession` + `HKLiveWorkoutBuilder` (HR samples collected continuously), with
metadata `HKMetadataKeyExternalUUID` = our `workout_session.id`; its UUID is also stored in
`workout_session.hk_workout_uuid`. Set cost and daily strain match it exactly by either.
Not yet: workouts logged on the phone alone, mindful minutes.

## SQLite (GRDB) — App Group container
File: `<App Group container>/Database/willtotrack.sqlite` (GRDB `DatabasePool`, WAL). Migrations
are append-only (`v1`, `v2`, …); never edit one that has run on my phone.

- `app_meta` (key PK, value) — v1. Keys: `exercise_dataset_version`.
- `exercise` — v1. (id PK [`<source>:<source_id>` | `custom:<UUID>`], name, category, equipment,
  primary_muscles JSON, secondary_muscles JSON, level?, mechanic?, force?, instructions JSON,
  demo_kind [dataset_gif|dataset_frames|alias|user_video|none], demo_files JSON, demo_ref?,
  thumbnail?, attribution?, source, source_id?, is_custom, user_edited, archived) + v2:
  `aliases` JSON (default `[]`).
  Seeding (on launch, when `exercise_dataset_version` differs from the bundle): insert new rows,
  update changed dataset rows keeping `archived`; never touch `is_custom` or `user_edited` rows;
  delete other rows no longer in the bundle (e.g. merged duplicates). From Phase 2.4, rows that
  workouts reference must be archived instead of deleted.

`v3_phase1b_tables` (Phase 2 ran before Phase 1B; reconciled additively). Ids are UUID strings;
datetimes are UTC (GRDB `YYYY-MM-DD HH:MM:SS.SSS`); `date` columns are local calendar dates
`YYYY-MM-DD`. Foreign keys are enforced (`PRAGMA foreign_keys`, GRDB default). `order` is spelled
`position` (SQL keyword). These tables stay empty until their phase, so a later migration may still
reshape them safely.
- `routine` (id, name, notes?, created_at, updated_at)
- `routine_item` (id, routine_id → routine CASCADE, exercise_id → exercise RESTRICT, position,
  target_sets?, rep_min?, rep_max? [rep_min ≤ rep_max], notes?). Indexes (routine_id, position),
  (exercise_id).
- `workout_session` (id, started_at, ended_at?, time_zone, routine_id? → routine SET NULL,
  session_rpe? [0–10, CR-10], hk_workout_uuid?, notes?). Indexes started_at, routine_id.
- `set_log` (id, session_id → workout_session CASCADE, exercise_id → exercise RESTRICT, position,
  set_type [warmup|working|drop|failure], reps? ≥ 0, weight_kg?, rpe? [6–10], rir? ≥ 0,
  started_at? (null when only "Done" was tapped), ended_at?, notes?). Indexes
  (session_id, position), (exercise_id, ended_at), ended_at.
- `set_metrics` (set_id PK → set_log CASCADE, hr_rise?, hr_cost?, hrr60?, drift?, computed_at,
  algo_version)
- `cardio_template` (id, name, structure JSON, created_at, updated_at)
- `daily_metrics` (date PK, rhr, rhr_baseline, hrv_ln, hrv_baseline, hrv_baseline_sd, strain,
  srpe_load, fitness, fatigue, form, recovery, recovery_components JSON (each input, z-score,
  weight), sleep_minutes, computed_at, algo_version)
- `journal_item` (id, name, kind [bool|time|amount|rating|note], unit?, active, position)
- `journal_entry` (date, item_id → journal_item RESTRICT, value_bool?, value_time?, value_num?,
  value_text?; PK (date, item_id), index item_id)

Seeding archives (rather than deletes) a stale dataset exercise that a set or routine references.

`v4_workout_logging` (Strength step B):
- `workout_session` + `name?`, `rest_ends_at?` (running rest timer; survives an app kill). In
  progress = `ended_at IS NULL`; at most one.
- `session_exercise` (id, session_id → workout_session CASCADE, exercise_id → exercise RESTRICT,
  position, tracking [weight_reps|duration|assisted], rest_seconds?, superset_group?, notes?).
  Index (session_id, position). Superset = same `superset_group` (UI later).
- `set_log` rebuilt (it had never held data): + `session_exercise_id` NOT NULL → session_exercise
  CASCADE, + `duration_seconds` (holds). `weight_kg` negative = assisted. A set is complete when
  `ended_at` is set (✓); `started_at` only when "Start set" was tapped. Indexes
  (session_exercise_id, position), session_id, (exercise_id, ended_at), ended_at.
  `updateSet` writes only editable columns, never the timestamps.
- `routine` + `rest_seconds?`; `routine_item` + `tracking?`, `hold_seconds?`, `rest_seconds?`,
  `superset_group?` (routine editor, step C).
- `app_meta` key `default_rest_seconds` (Settings; default 180).

Workout rules:
- "Previous" for set n = the nth completed set of that exercise in the most recent *finished*
  session containing it (in workout order). New exercises are pre-filled with that many sets
  (kg/reps/type copied); a first-time exercise gets one empty working set.
- Rest = exercise override ?? routine rest ?? Settings default ?? 180 s; starts on ✓, ends with a
  haptic in the app or a local notification when locked.
- Finish removes never-ticked sets and exercises left without a completed set.
- Volume = Σ kg × reps over completed non-warm-up sets with positive weight (assisted sets add 0).
- Custom exercise = my name + "based on" an existing exercise: copies category, equipment and
  muscles; demo = `alias` to the base's demo; `is_custom = 1`, id `custom:<UUID>`; names unique
  (case-insensitive).

`v5_routines` (Strength step C): `routine.position` (order in My Routines); `session_exercise` +
`target_rep_min?`, `target_rep_max?`, `target_hold_seconds?` (copied from the routine at start).

Routine rules:
- New routine exercise defaults: 3 × 8–12 reps (timed moves 3 × 30 s), rest = routine default.
- Start routine → session named after it with `routine_id`; per exercise: last time's warm-ups on
  top, then `target_sets` working sets pre-filled from last time's working sets (extras copy the
  last); tracking = item ?? last used ?? suggested; rest/targets/notes copied. Empty reps boxes show
  the target range as a hint.
- Rest = exercise (routine item) ?? routine ?? Settings ?? 180 s.
- "Save as routine" = finished workout's exercises, order, completed working-set counts and rep
  range (min–max reps done); links the session to it. "Update routine" = same, but keeps rep range,
  hold, rest and notes for exercises already in the routine; exercises not done are removed.
- Deleting a routine keeps its workouts (`routine_id` set to NULL).

## Exercise library — bundled `exercises.json`

Built by `scripts/import_exercises.py` from hasaneyldrm/exercises-dataset (text MIT; media
© Gym visual) and yuhonas/free-exercise-db (public domain). Duplicates are merged, preferring the
hasaneyldrm record and filling level/mechanic/force/secondary muscles from free-exercise-db.
Names are compared ignoring word order, plurals, hyphens, apostrophes and the record's own
equipment words.

Curated additions [OUR DESIGN], both committed and easy to extend:
- `scripts/exercise_aliases.json` — common gym names on dataset exercises ("Nordic curl" →
  Natural Glute Ham Raise, "Bulgarian split squat" → Dumbbell Single Leg Split Squat). Each entry
  repeats the target name; a mismatch fails the import.
- `scripts/exercise_extras.json` — common exercises missing from both datasets (source
  `willtotrack`, e.g. Reverse Nordic Curl, Belt Squat, Copenhagen Plank, Larsen Press).
  `demo_alias` borrows another exercise's demo when the movement is the same (Pause Squat → Barbell
  Full Squat); otherwise no demo until I record one.

Search matches every word against the name or an alias plus the equipment name, ignoring case,
accents, hyphens and apostrophes, and expands `db`/`bb`/`kb`.

- `ios/WillToTrack/Resources/exercises.json` — committed. Top level: `dataset_version` (hash of
  the exercise list; reseed when it changes), `muscles`, `attributions` (licence text + Gym visual
  notice), `exercises`.
- Each exercise: `id` (`<source>:<source_id>`, stable), `source`, `source_id`, `merged_from`
  [{source, source_id}], `name`, `category`, `equipment`, `primary_muscles`,
  `secondary_muscles`, `level`, `mechanic`, `force` (null when unknown), `instructions` [steps],
  `aliases` [names], `demo` {kind: `gif`|`frames`|`alias`, files, ref (alias target id),
  thumbnail, attribution} or null.
- Media → `ios/WillToTrack/ExerciseMedia/` — **gitignored** (Gym visual media isn't licensed for
  redistribution; the repo is public). Xcode bundles it flat at the app bundle root, so files are
  looked up by name: `gv_<id>.gif` + `gv_<id>_thumb.jpg` (180×180, never resized),
  `fedb_<id>_<n>.jpg`. A fresh clone has no media until the script is re-run.

### Muscle taxonomy (20)

| id | muscle | id | muscle |
|---|---|---|---|
| `quads` | quadriceps | `upper_back` | rhomboids, mid traps, teres |
| `hamstrings` | hamstrings | `traps` | upper trapezius |
| `glutes` | gluteals | `lower_back` | erector spinae |
| `adductors` | inner thigh | `front_delts` | anterior deltoid |
| `abductors` | outer hip (glute med/min, TFL) | `side_delts` | lateral deltoid |
| `calves` | gastrocnemius + soleus | `rear_delts` | posterior deltoid (+ rotator cuff) |
| `chest` | pectorals (+ serratus anterior) | `biceps` | biceps + brachialis |
| `lats` | latissimus dorsi | `triceps` | triceps |
| `abs` | rectus abdominis / "core" | `forearms` | forearm, wrist, grip |
| `obliques` | obliques | `neck` | neck (incl. levator scapulae, SCM) |

Mapping rules (judgment calls are printed by the script for review):
- Source "shoulders"/"delts"/"deltoids" are split by name cue: rear (rear, reverse fly, face pull,
  external rotation…) → side (lateral, upright, Y-raise…) → front (front, press, overhead…).
  No cue → `front_delts` (printed). As a *secondary* muscle without a cue: `rear_delts` when the
  exercise is a pull (primary lats/upper back/traps), else `front_delts`.
- `abs` becomes `obliques` (with `abs` secondary) for twists, side bends, side planks, woodchops,
  Pallof presses.
- Approximate: middle back/rhomboids/back → upper_back, spine → lower_back, core → abs,
  brachialis → biceps, rotator cuff → rear_delts, serratus anterior → chest, soleus → calves,
  wrist/hand/grip → forearms, groin/inner thighs → adductors, levator scapulae/SCM → neck.
- Dropped (not in the taxonomy): hip flexors, ankles, feet, ankle stabilizers, shins. Cardio
  records ("cardiovascular system") have no muscle.

### Equipment and category vocabularies

- `equipment`: barbell, ez_bar, trap_bar, dumbbell, kettlebell, cable, machine, smith_machine,
  band, bodyweight, medicine_ball, exercise_ball, foam_roller, cardio_machine, other.
- `category`: strength (incl. powerlifting), olympic, strongman, plyometrics, stretching, cardio.

`v6_journal` (Phase 4): `journal_item` + `key` (unique; built-ins like `creatine`),
`insight_threshold` (time = minutes after midnight, amount = "more than", rating = "at least"),
`insights_enabled`, `health_source` (caffeine_time | alcohol_drinks | water_ml | mindful_minutes),
`created_at`; `journal_entry` + `source` (manual | health), `updated_at`. `active = 0` = archived
(history kept). Default items are added once by key. A Health pre-fill never overwrites a manual
entry. "Same as yesterday" copies the previous day's answers into empty active items only.
`app_meta` key `journal_reminder_time` ("HH:MM"). Check-in date defaults to yesterday before 14:00.

`v7_set_cost` (Phase 6): `set_metrics` + `baseline_bpm`, `peak_bpm`, `samples`, `quality` (null =
ok; no_start | sparse_hr | no_baseline | hr_spike); `hr_cost` is in HRR·min and `drift` is a ratio
(cost ÷ first identical set). New `session_metrics` (session_id PK → workout_session CASCADE,
hk_workout_uuid, hr_trimp, hr_minutes, hr_coverage, srpe_load, hr_rest_bpm, hr_max_bpm,
hr_max_source [observed|tanaka], sex, computed_at, algo_version). Computed when a finished workout
is opened (or Recompute); `workout_session.hk_workout_uuid` is set to the matched Apple workout.
`app_meta` keys `profile_sex`, `profile_birth_date`, `profile_hr_max_observed`, `profile_hr_max_checked`.

## Export (Phase 3)

`WillToTrackStorage/Export/ExportRegistry.swift` is the column registry: every dataset, column,
type, unit and description. README.md in each export is generated from it; tests fail if a column
lacks a description or if any SQLite column is missing from the registry. Export column names carry
units even where the DB column doesn't (`duration_seconds` → `duration_s`, `rhr` → `rhr_bpm`).

- Zip = one file per dataset + README.md + manifest.json (app version, export time, time zone, UTC
  offset, range, row counts, current algo_version and algo_versions present per computed dataset).
- Timestamps ISO-8601 with the export time zone's offset (`+05:30`); dates `YYYY-MM-DD`; CSV RFC 4180
  with CRLF, empty = null, lists joined ` | `; JSON arrays of objects in column order.
- Date range filters activity (workouts/sets by workout start, Health samples by start, daily
  tables by date); reference tables (exercises, routines, journal items, settings) are always whole.
- Apple Health: quantity types, sleep stages, mindful sessions, workouts (energy, distance, avg/max
  HR), profile (date of birth, sex). Not yet: beat-to-beat HR series and workout GPS routes.
- Zipped with Foundation's NSFileCoordinator (`.forUploading`) — no dependency, no network.

`v8_daily_scores` (Phase 5): `daily_metrics` + rhr_baseline_sd, hrv_rolling/lower/upper/flag,
sleep_baseline(_sd), recovery_calibrating, strain_score/reference/calibrating, sleep_need,
sleep_score, sleep_calibrating. New `workout_load` (id = HK UUID or `session:<id>`, date, start, end,
activity, source hr|srpe|none, load AU, hr_coverage, session_id, computed_at, algo_version).
`DailyMetricsPipeline` (iOS app): first run backfills 365 days from HealthKit; later runs re-read
the last 7 days and recompute the whole series from stored inputs (`WillToTrackAlgorithms.DailySeries`,
same as research `metrics/daily.py`). Runs when the app comes to the foreground (≤ every 10 min) or on
pull-to-refresh. No background delivery yet.

`v9_cardio` (Phase 7):
- `cardio_template.structure` = `CardioPlan` JSON (activity, location, warmup, blocks of
  work/recovery steps × iterations, cooldown; goal open/time/distance; target none / zone n /
  heartRate bpm / percentHRMax / pace s/km). The template id doubles as the WorkoutKit plan id.
- `cardio_session` (id = Apple workout UUID, template_id → cardio_template SET NULL, plan_name, start,
  end, activity, duration_s active, distance_m, avg/max HR, hr_rest/hr_max used, zone_source,
  zone1–5_bpm lower edges, below_zone_s + zone1–5_s, banister/edwards TRIMP, hr_coverage, hrr60 +
  source, alignment, computed_at, algo_version). Display-only — strain stays in `workout_load`.
- `cardio_step` (session_id, position) PK → cascade: kind, block, iteration, goal, target, start_s,
  end_s, mean_hr, in/below/above fraction, distance_m, pace_s_per_km, hit.
- `cardio_split` (session_id, position) PK → cascade: distance_m, seconds.
- `workout_load` rebuilt so `source` may be `overlap` (§11 rule).
- Zone override: app_meta `profile_zones_bpm` = "z1,z2,z3,z4,z5" lower edges (absent = Karvonen).

`v10_watch_logger` (Phase 9):
- `workout_session.source` = `phone` | `watch`. A Watch workout in progress is not the iPhone's
  active workout (only `source = phone` counts), so the two never fight over "Resume workout".
- `journal_item.on_watch` (bool, default true): yes/no item offered on the Watch.
- `watch_workout_sync` (session_id PK → workout_session cascade, revision, received_at): the
  highest Watch revision stored. The Watch sends the whole session (`WatchWorkoutPayload`:
  session + session_exercise + set_log rows with Watch-made UUIDs) after every change; the
  iPhone replaces its copy only when the revision is newer, so retries/duplicates are no-ops.
- Routines go to the Watch as `WatchRoutine` (exercises with sets pre-filled by the same rule as
  "Start routine": last time's warm-ups + target working sets copied from last time).

`v11_records` (Phase 2 E): derived tables, rebuilt from history in the migration and after every
set change (same transaction):
- `personal_record` (id = session|exercise|kind|weight, exercise_id → cascade, session_id →
  cascade, set_id → set null, kind, weight_kg (reps_at_weight), value, previous_value,
  achieved_at, algo_version).
- `award` (id e.g. `sessions_10`, kind, title, detail, value, achieved_at, session_id → set null,
  algo_version). Bodyweight for ratio trophies: app_meta `profile_body_weight_kg`.
- Storage now depends on WillToTrackAlgorithms (PR / trophy rules run inside the write).

## Widget snapshot — JSON file in App Group (not SQLite)
`widget_snapshot.json` (`WidgetSnapshot`, version 2) — widgets read only this file. Built from the
database by `AppDatabase.buildWidgetSnapshot` and rewritten by the app's `WidgetPublisher` whenever
daily_metrics, journal, routines or workouts change (GRDB observation), then
`WidgetCenter.reloadAllTimelines()`. Fields: version, date (metrics day), updated_at (when the metrics
were computed from Health — drives "updated N h ago"), written_at, recovery / strain / sleep
{value, calibrating_remaining}, hrv {flag −1/0/+1 or null}, status (§4b line), routine {id, name,
usual_start_minute, done_today} or null, journal {date (check-in day), answered, total, toggles
[{id, key, name, done}] for active yes/no items, creatine first}.
Avoids SQLite file locks in the shared container (iOS kills suspended apps holding them, 0xdead10cc).
Interactive App Intents (e.g. ✓ Creatine) may do one small journal write via WillToTrackStorage.
The same snapshot is sent to the Watch via WatchConnectivity for complications.
Other App Group files (JSON lists of `PendingJournalToggle`): Watch `pending_journal.json` (ticks
made on the Watch, until the iPhone confirms them); iPhone `watch_inbox.json` (ticks received while
the database was suspended) and `watch_applied.json` (last 100 applied tick ids, sent back as acks).
Watch ticks become ordinary `journal_entry` rows (source manual), so they're in the export.

## Conventions / open questions
- Primary keys for anything that can be created on the Watch are UUIDs (sync without conflicts).
- Timestamps stored in UTC + local timezone identifier. OPEN: day boundary for sleep/HRV (see ALGORITHMS.md).
- OPEN: weight unit display (kg/lb); bodyweight, assisted, per-side and timed/distance sets.
- `journal_entry` primary key = (date, item_id).
- OPEN: rule for writing phone-logged strength workouts to HealthKit when an Apple Workout overlaps.

Every computed table stores `algo_version` so recalculating after a formula change is traceable.
