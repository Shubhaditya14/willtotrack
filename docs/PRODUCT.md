# PRODUCT.md — what we're building

## Goal
Replace Bevel with a private app I fully control: no AI, no cloud, every number explainable,
every byte exportable.

## Navigation

Tabs: **Today · Strength · Cardio · Journal · Settings**. The exercise library is not a tab: it opens from
Strength ▸ Exercises (browse, create custom exercises) and from the "Add exercise" picker inside a
workout or routine. A "Resume workout" banner shows on every tab while a workout is in progress.

## Modules

### 1. Today (home)
- **Built 2026-12-10:** three animated dials — RECOVERY (0–100%, red < 34, yellow 34–66, green
  ≥ 67), STRAIN (0–100), SLEEP (% of need) — each "Calibrating — N more …" until its history minimum;
  a rule-based status line; cards for HRV vs normal range, resting HR, fitness/fatigue/form, VO2
  max, the day's workouts with their strain contribution, and journal status. Tap any dial/card →
  Explain sheet (inputs, formula in words, ALGORITHMS.md source, data-quality notes). Previous days
  via ◀ ▶, the date picker or a swipe on the dials. Pull to refresh recomputes.
- Recovery score, strain so far, last night's sleep, resting HR, HRV vs baseline.
- Each score tappable → shows inputs and formula ("why is it 62%?").

### 2. Strength (Lyfta-style)
- Exercise library from open dataset (`scripts/import_exercises.py`) + **custom exercises**
  (e.g. Zercher RDL) with equipment, primary/secondary muscles, optional demo source
  (dataset GIF, another exercise's demo, or my own recorded video clip).
- **Start workout** from the Strength tab, then "Add exercises" (multi-select picker, recently
  used first, "New exercise based on …"). Set table SET · PREVIOUS · KG · REPS · RPE · ✓, pre-filled
  from last time; tracking per exercise: weight × reps, time (holds), assisted (−kg). Minimise to a
  "Resume workout" bar on every tab. Finish → session RPE (now, or reminder in 30 min) → summary.
- **My Routines** (pinned under Exercises on the Strength tab): create/edit (name, notes, rest,
  exercises with sets × rep range or hold, rest override, notes), duplicate, delete, reorder.
  Tap → preview → Start routine loads every exercise and set. After a workout: Save as routine /
  Update routine.
- **Muscle map** (radar chart of sets per muscle group, ALGORITHMS.md §9): on every workout summary
  and past workout, and a "This week" card on the Strength tab with all 20 muscles and past weeks.
- Workout logging: sets × reps × weight, RPE/RIR, set type (warmup/working/drop/failure), notes.
- Precise set **start/end timestamps** (needed for per-set HR metrics).
- Auto rest timer, routines/templates pre-filled from last session.
- History: PRs, estimated 1RM, volume per exercise, weekly sets per muscle, muscle heatmap.
- **PRs and trophies (built 2026-12-21, ALGORITHMS §9b/§9c):** heaviest, e1RM, most reps at a
  weight, set volume, longest hold, session volume — trophy badge + haptic on the set live, a
  "🏆 N personal records" card (old → new) on the summary and on past workouts; warm-ups never
  count, first workout = baseline. Strength ▸ Trophies: earned + next up with progress (workouts,
  weekly streaks, lifetime volume, bodyweight ratios — bodyweight in Settings ▸ Profile).
- **History editing and exercise detail (built 2026-12-21):** past workout ▸ Edit (type, kg, reps,
  seconds, RPE, add/delete sets, remove exercise; PRs/trophies/set cost recompute) and Delete
  workout. Exercise screen: my records table, progress chart (e1RM / top set / volume or longest
  hold, PR days in yellow), full history with links to each workout.
- Progression hints (rule-based, from ALGORITHMS.md).
- Session RPE (CR-10) prompt ~30 min after each workout (notification), in-app fallback if missed.

### 3. Per-set physiological cost
- **Built 2026-12-10:** a finished workout's page shows "Cardio cost": HR curve with set windows
  shaded, per set "felt RPE 8 · cardio cost: high (82nd percentile for this exercise)" or "—" with
  the reason, and sRPE load next to HR-TRIMP. No Watch workout → "Start a strength workout on your
  Watch next time to get set HR data". Settings ▸ Profile holds sex and date of birth.
- For each set: HR rise, HR cost above pre-set baseline (%HRR·time), 60 s HR recovery,
  fatigue drift across identical sets. Shown next to my RPE ("felt 7, body says 9").
- Phase later: bar/rep velocity from Watch motion sensors (VBT).

### 4. Cardio
- Builder for structured workouts (warmup, intervals, zone targets, cooldown).
- Send to Apple Workout app via **WorkoutKit**.
- Post-workout: time in zones, TRIMP, pace/splits, HR recovery.
- **Built 2026-12-11 (Cardio tab):** zones card (Karvonen, or my override in Settings ▸ Heart rate
  zones); my plans + presets (Zone 2 40 min, Norwegian 4×4, 6 × 1 km, tempo 20); builder with
  activity (only those Apple accepts), indoor/outdoor, warm-up, repeating work/recovery blocks
  (time / distance / open; zone, bpm, % HRmax or pace target), cool-down, live Apple checks; plan
  screen with Apple's preview sheet (send to Watch) and scheduling. "Recent cardio" lists the last
  30 days of Apple Health cardio workouts, analysed in the background: moving time, distance, pace,
  avg/max HR, time in zones, Banister + Edwards TRIMP, HRR60, per-interval target hit, km splits,
  and how much it added to daily strain (once).

### 5. Recovery / strain / sleep / trends
- Daily strain = Banister TRIMP of all workouts (non-workout activity excluded for now).
- Strength load (sRPE) shown as its own trend, not added to strain.
- Acute vs chronic load (fitness-fatigue model).
- Recovery from HRV + resting HR vs personal baselines, sleep as modifier.
- Long-term trends: VO2 max, RHR, HRV, HR recovery, weight (if logged).

### 6. Journal
- **Journal tab** (built 2026-12-10): check-in with big targets and "Same as yesterday"; date
  defaults to yesterday before 14:00; Health pre-fill labelled "from Health" (my edit wins); Items
  screen (add/edit/reorder/archive, evening reminder; long-press the reminder → "Log creatine ✓");
  item pages with streak + consistency; Insights (block-bootstrap CI, n ≥ 10 each side).
- Daily check-in, customizable items: yes/no, time-of-day, amount, 1–5 rating, note.
- Defaults: creatine, last meal time, last caffeine time, alcohol, screens in bed, stretching,
  morning sunlight, stress, soreness.
- Auto-fill from HealthKit where types exist (caffeine, water, alcohol, mindful minutes).
- Insights: next-day metrics on yes vs no days, with sample size and uncertainty; hidden until
  ≥10 days each side. Creatine shown as consistency/streak, not correlated.
- Evening reminder notification; "same as yesterday" quick fill.

### 7. Export
- Settings ▸ Export data: datasets (every SQLite table, the joined `sets_with_exercise`, every
  Apple Health type we read), range 7d/30d/90d/1y/All, CSV or JSON, one-tap "Export everything";
  one zip with README.md + manifest.json, shared via the share sheet (Files, AirDrop). Progress +
  cancel; Health data streamed in batches.
- Pick metrics + date range → CSV or JSON via share sheet.
- Includes HealthKit-derived data, our computed metrics, workouts, sets, journal.
- One-tap "everything" export.

### 8. Widgets & complications (WidgetKit)
- iOS Home Screen: recovery ring, strain, today's planned workout, journal quick-log.
- iOS Lock Screen: recovery %, strain.
- Watch complications: circular recovery gauge, rectangular recovery/strain/sleep, inline text,
  corner. Smart Stack support.
- Interactive buttons (e.g. "✓ Creatine") via App Intents.
- Widgets read a JSON snapshot in the App Group. Complications need a (minimal) Watch app that
  receives the snapshot from the iPhone via WatchConnectivity — App Groups don't span devices.
- **Built 2026-12-11:** iOS "Today" widget (small recovery ring; medium three rings + status + next
  routine; Lock Screen circular gauge, rectangular, inline) and "Journal buttons" widget (small and
  Lock Screen rectangular: ✓ Creatine + one item chosen in Edit Widget). Watch: "Recovery"
  complication (circular gauge, rectangular, inline, corner; shows "Start Push A" in the Smart
  Stack around my usual gym time) and "Journal buttons" (rectangular / circular). Minimal Watch
  app: dials, status, today's routine, journal buttons. Stale state: "Updated N h ago" after 3 h,
  "Yesterday's scores" after midnight.

### 9. Watch app (later phase)
- Strength logger on wrist (tap set done → precise timestamps), runs HKWorkoutSession so HR is
  sampled continuously during lifting.
- Quick journal logging.
- **Built 2026-12-11:** routine picker (routines from the iPhone, sets pre-filled from last time);
  set screen with Start / Done (timestamps), Digital Crown for kg (2.5 steps), reps or seconds —
  tap the value to choose; later open sets at the same weight follow; RPE picker after each set;
  rest timer with two strong taps when it's over; live HR; swipe left for controls (elapsed, Water
  Lock, add set, finish with session RPE, discard, sync status), right for the exercise list;
  summary after finishing. Saved after every tap; relaunch mid-workout resumes the sets and the
  HKWorkoutSession. Journal: yes/no items with "Show on Apple Watch" on.

## Phase plan

| Phase | Deliverable | Done when |
|---|---|---|
| 0 | Research + setup: parse Health export in Python, draft ALGORITHMS.md, create Xcode project & targets | Python prints my RHR/HRV/VO2 history; empty app runs on my iPhone |
| 1 | HealthKit hello-world + WillToTrackCore package + GRDB database in App Group | App shows latest RHR, HRV, VO2 max on device |
| 2 | Exercise library import + strength logger (phone) + routines + history | I log a real gym session |
| 3 | Export (CSV/JSON) for everything so far | I can hand a file to Claude |
| 4 | Journal + reminders + insights | Check-in takes <20 s |
| 5 | Algorithms: TRIMP, daily strain, fitness-fatigue, HRV baseline, recovery (Python → Swift, fixtures pass) | Today screen shows real scores |
| 6 | Per-set HR cost (matching Apple Workout HR to logged set timestamps) + sRPE | Set screen shows HR metrics |
| 7 | Cardio builder + WorkoutKit + post-workout analysis | A custom interval session runs on my Watch |
| 8 | Widgets + minimal Watch app (WatchConnectivity snapshot receiver) + complications + interactive buttons | Recovery on my watch face |
| 9 | Full Watch app: strength logger + HKWorkoutSession + Watch→iPhone set sync | I log sets from my wrist |
| 10 | VBT experiments (motion sensors) | Research-grade, optional |
