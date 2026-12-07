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
- `exercise` (id, name, equipment, primary_muscles JSON, secondary_muscles JSON, source,
  source_id, demo_kind [dataset_gif|alias|user_video|none], demo_ref, is_custom, archived)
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
