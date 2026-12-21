# DECISIONS.md

Format: date — decision — why. Append, don't rewrite.

- 2026-12-07 — Personal app, installed via Xcode, never App Store — privacy + no review overhead.
- 2026-12-07 — No network, no AI, no third-party analytics — privacy, explainability.
- 2026-12-07 — All algorithms from published research (ALGORITHMS.md) — trust + explainability.
- 2026-12-07 — Not decompiling Bevel; black-box comparison + literature only.
- 2026-12-07 — SQLite via GRDB over SwiftData — explicit schema, SQL for stats/export, easy
  to reason about; DB in App Group so widgets/complications can read.
- 2026-12-07 — Shared local Swift package `WillToTrackCore` with pure `WillToTrackAlgorithms` — testable from
  terminal with `swift test`, shared by app, watch, widgets.
- 2026-12-07 — Python-first algorithm prototyping with golden fixtures for Swift parity.
- 2026-12-07 — Exercise data: hasaneyldrm/exercises-dataset (MIT text data; GIFs © Gym visual,
  180×180, attribution required — check their terms) + yuhonas/free-exercise-db (public domain)
  as fallback. Custom exercises + own recorded demo videos supported.
- 2026-12-07 — Cardio v1 via WorkoutKit → Apple Workout app; own Watch app later.
- 2026-12-07 — Free Apple developer account while building; paid (₹8,700/yr) once daily driver.
- 2026-12-07 — Fitness-fatigue uses normalized EWMA (CTL/ATL, τ 42/7), not raw Banister sums —
  raw form without gains k1/k2 makes Form meaningless; gains can't be fitted without performance tests.
- 2026-12-07 — Daily strain = workout Banister TRIMP only; sRPE kept as separate strength-load
  trend — different scales, no invented conversion factor.
- 2026-12-07 — Minimal Watch app moves into Phase 8 — complications run on the Watch and can't
  read the iPhone's App Group; they need WatchConnectivity.
- 2026-12-07 — Widgets read a JSON snapshot file, not SQLite — avoids shared-container lock
  kills (0xdead10cc); App Intents may do small journal writes.
- 2026-12-07 — Prefer yuhonas/free-exercise-db (public domain) as primary exercise source; the
  GIF dataset's licence is unverified.
- 2026-12-09 — TRIMP integrates per HR-sample interval (endpoint-mean HR, gaps > 120 s dropped) and
  returns HR coverage; < 50% coverage = "insufficient HR" — Apple HR is irregular; avoids fake low loads.
- 2026-12-09 — HRV baseline: 7-day rolling mean (≥ 3 nights) vs previous-60-day mean ± 0.5·SD of
  daily ln(SDNN) (≥ 14 nights), sleep-window readings only — matches Plews/Buchheit SWC = 0.5 × CV.
- 2026-12-09 — Observed HRmax = max over 2-sample runs with ≤ 3 bpm spread [OUR DESIGN] — filters
  optical spikes; Tanaka fallback.
- 2026-12-09 — Draft recovery = 100·Φ(mean of clamped z: HRV, −RHR, min(0, sleep)) [OUR DESIGN];
  guard/robust-baseline revisions deferred to Phase 5 after the illness-week finding.
- 2026-12-09 — Golden fixtures are generated from Python (`uv run write-fixtures`) with synthetic
  inputs only; a test fails if they are stale.
- 2026-12-09 — Minimum iOS 26 / watchOS 26 (was 18 / 11) — personal app; my iPhone runs iOS 27 and
  Watch watchOS 26+, so fewer availability checks and native access to iOS 26 / watchOS 26 APIs
  (incl. Smart Stack relevance widgets and controls for Phase 8).
- 2026-12-10 — Bundle ID prefix `com.shubhaditya14.willtotrack` (+ `.watchkitapp`, `.widgets`,
  `.watchkitapp.widgets`) and App Group `group.com.shubhaditya14.willtotrack` —
  `com.shubhaditya.willtotrack` is already registered by another developer account.
- 2026-12-10 — Swift 6 language mode on all four targets; app targets keep Xcode's defaults
  (MainActor default isolation, approachable concurrency).
- 2026-12-10 — Entitlements: HealthKit (no clinical records, no background delivery) on both apps,
  App Group on all four targets, no Background Modes until a feature needs them (HealthKit
  background delivery in Phase 5/8, workout processing on the Watch in Phase 9).
- 2026-12-10 — Widget extensions link only WillToTrackModels + WillToTrackStorage; Algorithms is
  linked into the two apps only — widgets display precomputed values and never compute.
- 2026-12-10 — Xcode 27 project format (`project.xcproj`) with folder-synchronized groups. Project
  changes go through Xcode; mechanical text edits (renames/find-replace) only with Xcode closed,
  verified by `xcodebuild`.
- 2026-12-10 — Physical Watch runs deferred; the watchOS simulator is used until Xcode can see my
  Watch (iPhone is connected, Watch doesn't appear in Devices).
- 2026-12-10 — Supersedes the Watch deferral above: the Watch now appears in Xcode and the app runs
  on it (Series 10, watchOS 27.0.1). The "Could not get trait set for device Watch7,11" asset
  warning is harmless.
- 2026-12-10 — Exercise library prefers hasaneyldrm/exercises-dataset text, filling gaps from
  free-exercise-db (supersedes the 2026-12-07 preference) — its licence is now verified: text MIT,
  media © Gym visual and not licensed to us by cloning.
- 2026-12-10 — Gym visual media never enters git (the repo is public): `import_exercises.py` copies
  it into gitignored `ios/WillToTrack/ExerciseMedia/`, which Xcode bundles locally. Only
  `exercises.json` (MIT + public-domain text) is committed.
- 2026-12-10 — 20-muscle taxonomy (DATA_MODEL.md) with name-cue rules for deltoids and obliques
  [OUR DESIGN]; unmappable terms (hip flexors, ankles, feet, shins) are dropped and printed.
- 2026-12-10 — Phase 1B's GRDB database work moves into Phase 2.2 (seeding needs it); the HealthKit
  Today screen waits until after Phase 2.
- 2026-12-10 — Common gym names the datasets lack are handled with curated data [OUR DESIGN]:
  aliases on existing exercises (Nordic curl, Bulgarian split squat, RDL, pec deck…) and ~20
  "willtotrack" extras for truly missing lifts (reverse Nordic, belt squat, Copenhagen plank…);
  same-movement variants borrow a dataset demo via `demo_alias`.
- 2026-12-10 — Reseeding deletes dataset rows that left the library (merged duplicates) unless
  custom or edited; once workouts reference exercises (Phase 2.4) those rows are archived instead.
- 2026-12-10 — Phase 2 before 1B, reconciled via additive migrations: `v1` and
  `v2_exercise_aliases` (already on my phone) are untouched; `v3_phase1b_tables` adds every remaining
  DATA_MODEL table with foreign keys, CHECKs and date/session indexes. The DB was already in the App
  Group (`group.com.shubhaditya14.willtotrack`), so no file move was needed; no workouts/sets/custom
  exercises existed to preserve (the logger isn't built yet).
- 2026-12-10 — Exercise references use ON DELETE RESTRICT; reseeding archives stale dataset
  exercises that a set or routine uses instead of deleting them.
- 2026-12-10 — HealthKit: read-only, one permission sheet for every DATA_MODEL read type plus date of
  birth and biological sex (Phase 5 needs them). HealthKit is imported only by the iOS app target's
  `HealthKitDataSource`; everything else uses the `HealthDataSource` protocol and plain values.
- 2026-12-10 — Today "last night" = Apple Watch sleep session (3 h gap split, as in research) ending
  most recently before noon today — a display rule; the metric day boundary stays OPEN.
- 2026-12-10 — Navigation: tabs Today · Strength · Settings; the exercise library moves from its
  own tab to Strength ▸ Exercises and the in-workout "Add exercise" picker (no NavigationStack of
  its own, so either caller can host it).
- 2026-12-10 — Strength work reordered by request: Start workout + logger first (step B), then
  routines (C), PRs/trophies (E), history/exercise detail (F).
- 2026-12-10 — Custom exercises are just a name "based on" an existing exercise (inherits muscles,
  equipment, category, demo via alias) — no long form; created from the Add-exercise picker or
  Strength ▸ Exercises.
- 2026-12-10 — The database is the workout's single source of truth: every edit is written at once
  (serialised in tap order) and the screen observes SQLite, so a force-quit loses nothing.
- 2026-12-10 — Session RPE (Foster CR-10) is offered at Finish, with a "remind me in 30 min" option
  to follow Foster's ~30-minute protocol; per-set RPE stays the separate RIR-based scale.
- 2026-12-10 — Routines store targets (sets, rep range or hold, rest, notes); starting one copies
  targets into the workout and pre-fills values from last time, so a routine never goes stale
  on weights. "Update routine" keeps my rep ranges and drops exercises I skipped.
- 2026-12-10 — Muscle map = radar chart of weekly / per-workout sets per muscle group using the §9
  fractional rule (primary 1, secondary 0.5; ticked non-warm-up sets). 10 spokes rolled up from the
  20 muscles, each set counted once per spoke; full 20-muscle bars underneath.
- 2026-12-10 — Phase 3 export built before Phase 2 steps E/F by request. README is generated from
  a code registry (tests enforce full column coverage); timestamps use the export time zone's offset
  (sessions also keep their own `time_zone` column); zipping via NSFileCoordinator (no dependency).
  Beat-to-beat HR series and workout GPS routes are listed as "not exported yet".
- 2026-12-10 — Journal insights use the §10 moving block bootstrap (7-day blocks, 2,000 resamples,
  SplitMix64 seed 1 shared by Python and Swift for identical intervals) — not Welch, because days are
  autocorrelated. Only answered days count; outcomes are next-morning values. Time-item cutoffs are
  per item (I choose; defaults 22:00 meal, 14:00 caffeine).
- 2026-12-10 — Journal is a 4th tab (Today · Strength · Journal · Settings). Health pre-fill never
  overwrites my entry; "Log creatine ✓" is a background notification action.
- 2026-12-10 — Phase 6 prompt asked to "feed sRPE into daily strain per ALGORITHMS.md"; ALGORITHMS
  §1 (decision 2026-12-07) says the opposite, so sRPE stays separate and is shown next to HR-TRIMP.
  Change only with a new decision entry.
- 2026-12-10 — Per-set cost needs a real set start (the "Start set" tap); sets without one show
  "—" rather than an estimated window. §6 OPEN params set: 30 s baseline, 0.05 HRR·min drift floor.
- 2026-12-10 — Shared HR inputs, Banister TRIMP and HRR60 ported to Swift (WillToTrackAlgorithms)
  ahead of Phase 5 because §6 needs them; all match the Python fixtures.
- 2026-12-10 — Supersedes part of 2026-12-07: strength sessions without usable Watch HR count toward
  strain via a calibrated sRPE→TRIMP factor (fit through the origin on my own paired sessions, ≥ 10
  pairs). TRIMP stays the unit; sRPE is otherwise still separate.
- 2026-12-10 — Today dials: strain 0–100 = log against my 90-day 95th percentile; sleep = % of
  max(7 h, 60-night median); recovery = the §4 draft ported now, labelled "draft". Every score shows
  "Calibrating — N more …" until its history minimum is met.
- 2026-12-10 — Today redesign: three dials + rule-based status line + trend cards + Explain sheets;
  history recomputed on foreground (no HealthKit background delivery yet — needs a capability
  checkbox and may not be allowed on a free Personal Team).
- 2026-12-11 — Phase 7 cardio: a fifth tab (Cardio). Zones = Karvonen %HRR with decile edges
  [OUR DESIGN], overridable. Targets go to the Watch as bpm `HeartRateRangeAlert`s (frozen when
  sent), not Apple's zone numbers, so the Watch alerts on my zones. Presets cite Helgerud 2007 and
  Daniels. Template id = WorkoutKit plan id, so `HKWorkout.workoutPlan` links a finished workout back.
- 2026-12-11 — Interval boundaries are rebuilt from the plan's goals + pause events: the Watch's
  segment events in my export are km splits, not steps. Revisit after the first real custom
  workout (if HealthKit records per-step activities, use them instead).
- 2026-12-11 — Double counting: strain counts each Apple workout once by UUID; the cardio analysis
  is display-only. Added an overlap rule (two apps, one session → counted once) as a safeguard;
  my export has 0 overlapping workouts today.
- 2026-12-11 — New HealthKit read types (distance walking/running, cycling, rowing) for splits →
  the app asks for Health permission once more.
- 2026-12-11 — Phase 8 widgets read one JSON snapshot, rebuilt from the database on every relevant
  change (GRDB observation in the app) — not written by individual features.
- 2026-12-11 — Watch data path: **the iPhone sends the snapshot over WatchConnectivity** (option b),
  not on-watch computation (option a). (a) would duplicate the whole pipeline on the Watch, needs
  60+ days of baselines, and can't see my journal, routines, zone/profile settings (they live only
  in the iPhone's SQLite) — the two devices would disagree and the Watch battery would pay. (b): one
  source of truth; `updateApplicationContext` (latest state, delivered when the Watch app next
  runs) + `transferCurrentComplicationUserInfo` when the dials change (wakes the Watch app; ~50/day
  budget; only with our complication on the face). Cost: the Watch shows what the phone last
  computed (the phone computes when I open the app). Watch journal buttons queue locally and the
  Watch app forwards them with `transferUserInfo`.
- 2026-12-11 — iOS and Watch widget extensions each have their own small view files (the accessory
  views are near-duplicates). Sharing them would need a new package product added to both
  extension targets in the Xcode GUI; shared logic (snapshot, timeline plan, queue) lives in
  WillToTrackModels instead. Revisit if the views grow.
- 2026-12-11 — Widget journal buttons write to the check-in day (`JournalDay.defaultCheckIn`, same as
  the reminder's "Log creatine") and toggle (tap again to untick). iPhone: one direct journal write
  from the widget extension. Watch: queued and forwarded by the Watch app (it runs when the iPhone
  sends a snapshot, when I open it, or on a ~30-min background refresh).
- 2026-12-11 — Watch logger sync: the Watch sends the **whole session** (session + exercises + sets,
  UUIDs made on the Watch) with a revision after every structural change (start, set done, RPE,
  add set, finish); Crown edits ride along with the next one. The iPhone replaces its copy only
  for a newer revision (`watch_workout_sync`), so retries/duplicates are no-ops; transferUserInfo
  queues offline and keeps order; a message also goes when the iPhone is reachable. Acks come
  back in the application context → "Synced". The iPhone stays the source of truth; a Watch
  workout in progress is not the iPhone's active workout (`workout_session.source`).
- 2026-12-11 — Watch workouts are saved to Apple Health with `HKMetadataKeyExternalUUID` = session id
  and the UUID stored on the session → exact matching for set cost / strain (overlap matching
  remains for Bevel/Lyfta workouts). Set cost is retried on activation for 3 days because the
  Watch's workout reaches the iPhone's Health minutes later.
- 2026-12-11 — Crash/relaunch: WatchWorkoutState saved to the Watch app's container after every
  tap; `handleActiveWorkoutRecovery` → `recoverActiveWorkoutSession()`; if the system had ended
  the HK session, a new one starts (HR keeps recording; set cost reads HR over the whole session).
- 2026-12-21 — PRs and trophies are **derived tables recomputed from the sets** inside the same write
  as any set change (not incremental events), so editing/deleting an old workout can't leave a stale
  PR. One PR per kind per workout (old → new), first workout = baseline. Storage now depends on
  WillToTrackAlgorithms for this. Swift-only rules (app data only), like the muscle map.
- 2026-12-21 — Bodyweight trophies use my current bodyweight (Settings ▸ Profile, or Apple Health's
  latest body mass) and the heaviest actual set, not e1RM; lifts = a fixed list of barbell library
  exercises.
