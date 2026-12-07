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
- `daily_metrics` (date, rhr, hrv_ln, hrv_baseline, strain, fitness, fatigue, recovery,
  sleep_minutes, algo_version)
- `journal_item` (id, name, kind [bool|time|amount|rating|note], unit, active, order)
- `journal_entry` (date, item_id, value_bool, value_time, value_num, value_text)
- `widget_snapshot` (key, json, updated_at)

Every computed table stores `algo_version` so recalculating after a formula change is traceable.
