# CLAUDE.md — WillToTrack

> Claude Code reads this file at the start of every session. Keep it current.

## What this project is

A **private, personal iOS + watchOS health and training app** for one user (me). It replaces Bevel:
heart health, recovery, strain, sleep, VO2 max, cardio workouts, Lyfta-style strength logging,
a habit journal, widgets, Watch complications, and full data export.

It will never be on the App Store. It is installed from Xcode onto my own iPhone and Apple Watch.

## Non-negotiable principles

1. **Privacy first.** No network calls of any kind — no backend, no analytics, no crash reporters, no
   third-party SDKs that phone home. All data stays on device (HealthKit + local SQLite).
   If a feature seems to need the network, stop and ask me.
2. **No AI/ML features in the app.** Every metric is a transparent, deterministic formula.
3. **Science decides every algorithm.** Each metric must trace to a published source documented in
   `docs/ALGORITHMS.md` (paper, formula, our adaptation, validation plan). Do not invent formulas or
   constants. If no published method exists, say so explicitly, propose a design, and mark it
   `[OUR DESIGN]` in ALGORITHMS.md before implementing.
4. **Export everything.** Any data the app stores or computes must be exportable as CSV and JSON.
5. **Build from primitives, but don't reinvent Apple.** Use Apple's HealthKit values (HR, HRV SDNN,
   VO2 max, sleep stages) as raw inputs; compute our own derived metrics on top.
6. **I am new to iOS development.** When you introduce a new Apple concept (entitlement, App Group,
   WidgetKit timeline, HKWorkoutSession, etc.), explain it in 2–4 sentences in your reply.
   Anything that must be done in the Xcode GUI (signing, capabilities, adding targets), give me
   exact click-by-click steps instead of trying to edit `project.pbxproj` by hand.

## Tech stack (decided — see docs/DECISIONS.md)

- Swift 6, SwiftUI, Swift Concurrency (async/await). Minimum iOS 26 / watchOS 26.
- **Persistence:** SQLite via **GRDB** (explicit schema + migrations, real SQL for stats and export).
  Database file lives in the iPhone's **App Group container**. Widgets read a JSON snapshot there;
  complications get the snapshot via WatchConnectivity (App Groups don't span devices).
- **HealthKit** for reading health data; **WorkoutKit** for sending structured cardio workouts to
  Apple's Workout app; **HKWorkoutSession / HKLiveWorkoutBuilder** in our own Watch app later.
- **WidgetKit** for iOS widgets AND watchOS complications (accessory families).
- **WatchConnectivity** to sync logged sets / journal entries from Watch → iPhone. iPhone is the
  source of truth for our own database.
- **Python** (in `research/`) for prototyping algorithms on my real Apple Health export.
- No other third-party dependencies without asking me first.
- **Identifiers:** bundle IDs `com.shubhaditya14.willtotrack` (iOS app), `.watchkitapp` (Watch app),
  `.widgets` (iOS widgets), `.watchkitapp.widgets` (complications); App Group
  `group.com.shubhaditya14.willtotrack` on all four targets.

## Repo layout

```
CLAUDE.md                 ← this file
docs/
  PRODUCT.md              features, screens, phase plan (what to build, in order)
  ALGORITHMS.md           research-backed spec for every metric (source of truth for math)
  DATA_MODEL.md           SQLite schema + HealthKit types we read/write
  DECISIONS.md            short log of architecture decisions and why
research/                 Python prototyping (runs anywhere, no Mac needed)
  data/                   my Health export — GITIGNORED, never commit
  src/willtotrack_research/     parser + metric implementations
  fixtures/               golden test vectors exported for Swift tests (synthetic, safe to commit)
  notebooks/
scripts/
  import_exercises.py     converts open exercise dataset → app's bundled exercises.json
ios/
  WillToTrack.xcodeproj
  WillToTrack/                  iOS app target (UI, HealthKit queries, export, WorkoutKit)
  WillToTrackWatch/             watchOS app target
  WillToTrackWidgets/           iOS widget extension
  WillToTrackWatchWidgets/      watchOS widget extension = complications
  Packages/WillToTrackCore/     local Swift package shared by ALL targets
    Sources/
      WillToTrackModels/        plain structs/enums (Exercise, SetLog, JournalEntry, DailyMetrics…)
      WillToTrackAlgorithms/    PURE functions: TRIMP, load, recovery, set cost… no HealthKit/UI imports
      WillToTrackStorage/       GRDB database, migrations, queries, export
    Tests/
      WillToTrackAlgorithmsTests/  must match research/fixtures golden vectors
      WillToTrackStorageTests/
```

### Architecture rules

- `WillToTrackAlgorithms` is **pure Swift**: inputs are arrays of numbers/timestamps, outputs are numbers.
  No HealthKit, no SwiftUI, no database. This keeps it testable with `swift test` from the terminal.
- Every algorithm is implemented **twice**: first in Python (`research/`), then ported to Swift.
  Python writes JSON fixtures (input → expected output); Swift tests load them and must agree
  within a stated tolerance. Never change a formula in one place only.
- HealthKit access lives in the app targets behind a small protocol (`HealthDataSource`) so it can be
  faked in previews and tests.
- Widgets/complications only **read** precomputed values (`widget_snapshot.json` in the App Group).
  They never run heavy queries. Exception: interactive App Intents may do one small journal write.

## How to work with me

- Work in small, reviewable steps. Each step should end with something that builds and runs.
- Before writing code for a new feature, restate the plan in a few bullets and list any Xcode GUI
  steps I must do. Then implement.
- After changes: run `swift build` / `swift test` in `ios/Packages/WillToTrackCore` and, when relevant,
  `xcodebuild -scheme WillToTrack -destination 'generic/platform=iOS' build`. Report results honestly.
- Update the relevant doc in `docs/` whenever a decision, schema, or formula changes.
- Commit with clear messages after each working step (ask before pushing).
- Never commit anything from `research/data/` or any real health data.

## Current phase

See `docs/PRODUCT.md` → "Phase plan". Update this line as we progress:
**Phase 9 built 2026-12-11: Watch strength logger (HKWorkoutSession, Crown logging, rest haptics,
crash recovery, idempotent sync, exact HK matching). Phase 8 built (widgets, complications).
Phases 3–9 built (5, 7, 8, 9 awaiting device checks). Still open: Phase 2 steps E (PRs, trophies) and
F (history editing, exercise charts); HealthKit background delivery (optional GUI step); recovery
§4 OPEN fixes. Next: Phase 10 (VBT, optional) or Phase 2 E/F.**
Phase 0 done 2026-12-10. Phase 2 before 1B, reconciled with additive migrations (v3+). Strength
done: library + aliases/extras, custom exercises (name based on another), workout logger with rest
timer, routines, muscle map. Export: Settings ▸ Export data (registry in
`WillToTrackStorage/Export/ExportRegistry.swift`).
