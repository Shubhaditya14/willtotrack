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
