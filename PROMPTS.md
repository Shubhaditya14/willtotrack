# PROMPTS.md — paste these into Claude Code, one phase at a time

Run Claude Code from the repo root (`cd willtotrack && claude`). It reads CLAUDE.md automatically.
Start each phase in a fresh session. Don't paste the next phase until the current one's
"done when" (docs/PRODUCT.md) is true on your real device.

---

## Prompt 0A — Orientation (first session ever)

```
Read CLAUDE.md and everything in docs/. Then:
1. Summarize back to me, in under 15 bullets, what we're building, the principles, and the phase plan,
   so I can confirm you understood.
2. List anything in the docs that is ambiguous, contradictory, or technically wrong (including the
   formulas and citations in ALGORITHMS.md — flag any you're not confident about).
3. List every one-time setup step I must do on my Mac (Xcode, command line tools, Homebrew, Python
   env, Git) and check which are already done by running commands.
Do not write app code yet.
```

## Prompt 0B — Python research environment + Health export parser (OPTIONAL)

> The app itself never needs an export — it reads HealthKit live on your phone. This one-time export
> only exists so the formulas can be tested in Python on a Mac, which can't read your iPhone's Health
> data directly. Skip 0B/0C and go straight to Prompt 1A if you'd rather prototype in the app.

```
Phase 0, research. I've put my Apple Health export at research/data/export.zip (gitignored —
verify .gitignore covers it before doing anything else).

Set up research/ as a Python project (uv or venv, pyproject.toml, pandas, numpy, matplotlib, lxml,
pytest). Write src/willtotrack_research/parse_export.py that streams export.xml (it can be several GB — use
iterparse, don't load it all) and writes tidy Parquet files to research/data/parsed/:
heart_rate, resting_hr, hrv_sdnn, vo2max, hr_recovery, sleep (with stages), workouts (with type,
start, end), workout_hr (HR samples falling inside each workout), steps, caffeine, alcohol.

Then a notebook that plots the last 12 months of RHR, ln(HRV SDNN), VO2 max, and sleep duration,
and prints basic data-quality stats (sampling frequency, gaps, how many HRV samples per night).
Explain what you find about data quality — it will shape the algorithms.
```

## Prompt 0C — Algorithms in Python + golden fixtures

```
Phase 0/5, algorithms. Using docs/ALGORITHMS.md as the spec:
1. First verify each source and formula (TRIMP Banister/Edwards, fitness-fatigue, ln-HRV baseline
   with SWC, session RPE, HRR60, Epley/Brzycki). Correct ALGORITHMS.md where needed and tell me what
   you changed.
2. Implement each as a pure function in src/willtotrack_research/metrics/ with docstrings citing the source,
   and pytest unit tests with hand-computed cases.
3. Run them on my parsed data and show: daily TRIMP for the last 90 days, fitness/fatigue curves,
   HRV baseline band with flagged days, and a draft recovery score. Point out anything that looks
   physiologically implausible.
4. Write research/fixtures/*.json golden vectors using SYNTHETIC inputs (not my real data) with
   expected outputs and tolerances, for the Swift port to test against.
Mark each metric's status in ALGORITHMS.md.
```

## Prompt 1A — Xcode project creation (GUI guidance)

```
Phase 1. I've installed Xcode. Guide me click-by-click to create the Xcode project in ios/ exactly
matching the layout in CLAUDE.md:
- iOS App "WillToTrack" with a watchOS companion app "WillToTrackWatch" (SwiftUI, Swift, no Core Data/SwiftData)
- Widget extension for iOS "WillToTrackWidgets" and for watchOS "WillToTrackWatchWidgets"
- Capabilities: HealthKit (iOS + watch), App Groups (same group on all four targets), Background Modes
  as needed
- Info.plist HealthKit usage descriptions
- Signing with my free personal team; bundle IDs I should use
- Using folder-synchronized groups so files you create on disk show up in Xcode automatically
Then create ios/Packages/WillToTrackCore as a local Swift package with targets WillToTrackModels,
WillToTrackAlgorithms, WillToTrackStorage (+ tests), add GRDB as its only dependency, and tell me how to link it
to all four Xcode targets. Finally walk me through enabling Developer Mode on my iPhone and Watch and
running the empty app on both. Wait for my confirmation after each GUI section.
```

## Prompt 1B — HealthKit hello world + database

```
Phase 1. Implement:
- HealthDataSource protocol + HealthKitDataSource implementation: request read authorization for the
  types in docs/DATA_MODEL.md; fetch latest RHR, latest HRV SDNN, latest VO2 max, last night's sleep.
- A FakeHealthDataSource for SwiftUI previews.
- WillToTrackStorage: GRDB DatabaseQueue in the App Group container, migration v1 with the tables from
  DATA_MODEL.md, and tests.
- A simple Today screen showing the four values with timestamps.
Build, run tests, and tell me exactly what to tap on the phone the first time (HealthKit permission
sheet). Explain App Groups and HealthKit authorization in a few sentences.
```

## Prompt 2 — Exercise library + strength logger

```
Phase 2. 
1. Write scripts/import_exercises.py that downloads (or reads a local clone of)
   hasaneyldrm/exercises-dataset and yuhonas/free-exercise-db, merges and de-duplicates them, maps
   muscles to ONE normalized muscle taxonomy (define it in DATA_MODEL.md), and outputs
   ios/WillToTrack/Resources/exercises.json plus copies media into the app bundle. Keep the
   "© Gym visual — https://gymvisual.com/" attribution on every GIF-backed record and add an
   attribution screen in Settings. Don't upscale the 180×180 media.
2. Seed the exercise table from exercises.json on first launch (idempotent, keeps my custom ones).
3. Custom exercise creation: name, equipment, primary/secondary muscles, demo = dataset GIF | alias
   another exercise's demo | record/import my own short video | none. Add "Zercher RDL" and
   "Zercher Good Morning" as examples I can delete.
4. Logger: start empty workout or from routine; add exercises; log sets (reps, kg, RPE, RIR, set type);
   record precise started_at/ended_at per set (tap Start Set / Done); auto rest timer with haptic;
   pre-fill from last session; session RPE prompt at finish.
5. Routines CRUD, workout history, exercise detail with PR, e1RM chart, volume chart.
Work in sub-steps; after each, build and tell me what to try on the phone.
```

## Prompt 3 — Export

```
Phase 3. Build an Export screen: choose datasets (each SQLite table + each HealthKit type we read +
computed daily_metrics), date range, format (CSV or JSON, or a zip with both), plus "Export everything".
Use ISO-8601 timestamps with timezone, units in column names (weight_kg, hr_bpm), stable column order,
and include a README.txt in the zip describing every column and the algo_version of computed fields
(generate it from code so it never goes stale). Share via the share sheet. Add unit tests for the
CSV writer (escaping, empty values).
```

## Prompt 4 — Journal

```
Phase 4. Implement the journal from docs/PRODUCT.md §6: customizable items (kinds: bool, time,
amount, rating, note), default item set, HealthKit auto-fill for caffeine/water/alcohol/mindful,
"same as yesterday" fill, evening local notification at a time I choose, streaks, and the insights
screen using the stats in ALGORITHMS.md §10 (computed in WillToTrackAlgorithms, fixtures from Python).
Creatine shows consistency only. Journal data must appear in Export.
```

## Prompt 5 — Algorithms port to Swift

```
Phase 5. Port every [PYTHON DONE] metric from research/ to WillToTrackAlgorithms as pure functions.
Write Swift tests that load research/fixtures/*.json and assert results within tolerance — all must
pass. Then build a DailyMetricsPipeline in the app that pulls HealthKit data, runs the algorithms,
writes daily_metrics (with algo_version), and backfills history on first run. Show Recovery, Strain,
Fitness/Fatigue, HRV band on Today, each with an "Explain" sheet showing the inputs and formula.
Use HealthKit background delivery / BGTaskScheduler so it updates without opening the app; explain
the limits.
```

## Prompt 6 — Per-set HR cost

```
Phase 6. Implement ALGORITHMS.md §6. For each workout_session, find the overlapping HealthKit workout
(Apple Workout "Traditional Strength Training" on my Watch) and its HR samples, align with set_log
timestamps, compute set_metrics, and show them in the session detail next to my RPE
("felt 7 · cardio cost high"). Handle missing/noisy HR gracefully and show data-quality warnings.
Python prototype + fixtures first, then Swift.
```

## Prompt 7 — Cardio + WorkoutKit

```
Phase 7. Build a cardio workout builder (warmup, repeating interval blocks with HR-zone or pace
targets, recovery, cooldown) stored in cardio_template. Convert to WorkoutKit CustomWorkout, preview,
and schedule/send to my Watch's Workout app. Zones come from my HRmax/HRrest (ALGORITHMS.md shared
inputs). After the workout, show time in zone, TRIMP, splits, HRR60. Explain WorkoutKit permissions.
```

## Prompt 8 — Widgets + complications

```
Phase 8. Write a WidgetSnapshot (recovery, strain, sleep, today's routine, journal status) to the App
Group whenever daily metrics update, and reload timelines. Build:
- iOS: systemSmall/Medium recovery+strain, accessoryCircular/Rectangular/Inline Lock Screen widgets.
- watchOS complications: accessoryCircular (recovery gauge), accessoryRectangular (recovery/strain/
  sleep), accessoryInline, accessoryCorner, plus Smart Stack relevance.
- Interactive App Intent button "✓ Creatine" (and configurable journal item) on iOS and Watch.
Explain timeline refresh budgets and how complications get data onto the Watch.
```

## Prompt 9 — Own Watch app

```
Phase 9. Build the Watch strength logger: pick today's routine, tap to start/finish sets (precise
timestamps), adjust reps/weight with the Digital Crown, rest timer with haptics. Run an
HKWorkoutSession + HKLiveWorkoutBuilder (traditionalStrengthTraining) for the whole session so HR is
sampled continuously and the workout saves to HealthKit. Sync sets to the iPhone with
WatchConnectivity (transferUserInfo, idempotent IDs, handle phone unreachable). Add quick journal
logging on the Watch.
```

---

## General prompts you'll reuse

**When something breaks:** 
```
Build fails / app crashes with: <paste error>. Diagnose the root cause before changing anything,
explain it to me simply, then fix it and rebuild.
```

**Before ending a session:** 
```
Update CLAUDE.md "Current phase", docs/DECISIONS.md, and any changed docs. Commit with a clear
message. List what's left in this phase.
```

**Learning mode:** 
```
Explain the code you just wrote for <feature> as if teaching me Swift/SwiftUI — key concepts only,
with the 3 lines that matter most.
```
