# DATA_MODEL.md

Claude: refine this when implementing Phase 1–2. Keep it in sync with GRDB migrations.

## HealthKit (read)
heartRate, restingHeartRate, heartRateVariabilitySDNN, heartRateRecoveryOneMinute,
vo2Max, walkingHeartRateAverage, respiratoryRate, oxygenSaturation, sleepAnalysis (stages),
stepCount, activeEnergyBurned, bodyMass, dietaryCaffeine, dietaryWater,
numberOfAlcoholicBeverages, mindfulSession, workouts (+ HR series, routes).

## HealthKit (write)
Strength workouts we log on phone (if no Apple Workout covered it), mindful minutes (optional).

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

Planned (later migrations):
- `routine`, `routine_item` (exercise_id, order, target_sets, rep_range, notes)
- `workout_session` (id, started_at, ended_at, routine_id?, session_rpe, hk_workout_uuid?, notes)
- `set_log` (id, session_id, exercise_id, order, set_type, reps, weight_kg, rpe, rir,
  started_at, ended_at, notes)
- `set_metrics` (set_id, hr_rise, hr_cost, hrr60, drift, computed_at, algo_version)
- `cardio_template` (id, name, structure JSON)
- `daily_metrics` (date, rhr, rhr_baseline, hrv_ln, hrv_baseline, hrv_baseline_sd, strain,
  srpe_load, fitness, fatigue, form, recovery, recovery_components JSON (each input, z-score, weight),
  sleep_minutes, algo_version)
- `journal_item` (id, name, kind [bool|time|amount|rating|note], unit, active, order)
- `journal_entry` (date, item_id, value_bool, value_time, value_num, value_text)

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

## Widget snapshot — JSON file in App Group (not SQLite)
`widget_snapshot.json` written by the app after each recompute; widgets read only this file.
Avoids SQLite file locks in the shared container (iOS kills suspended apps holding them, 0xdead10cc).
Interactive App Intents (e.g. ✓ Creatine) may do one small journal write via WillToTrackStorage.
The same snapshot is sent to the Watch via WatchConnectivity for complications.

## Conventions / open questions
- Primary keys for anything that can be created on the Watch are UUIDs (sync without conflicts).
- Timestamps stored in UTC + local timezone identifier. OPEN: day boundary for sleep/HRV (see ALGORITHMS.md).
- OPEN: weight unit display (kg/lb); bodyweight, assisted, per-side and timed/distance sets.
- `journal_entry` primary key = (date, item_id).
- OPEN: rule for writing phone-logged strength workouts to HealthKit when an Apple Workout overlaps.

Every computed table stores `algo_version` so recalculating after a formula change is traceable.
