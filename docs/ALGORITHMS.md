# ALGORITHMS.md — research-backed metric spec

Rule: every metric below must have **Source → Formula → Our adaptation → Inputs → Validation**.
Python implementation first (`research/src/willtotrack_research/metrics/`), Swift port second;
golden fixtures (`research/fixtures/*.json`, `uv run write-fixtures`) must match. `ALGO_VERSION` = 1.
Status tags: `[DRAFT]` `[PYTHON DONE]` `[SWIFT DONE]` `[OUR DESIGN]` (no single published method).

Claude: before implementing any metric, verify the citation details and formula against the
original paper or a reliable secondary source, and fix this file if anything here is wrong.
Items marked **OPEN** must be decided (and recorded in DECISIONS.md) before that metric is implemented.

---

## Shared inputs  `[PYTHON DONE]` (`metrics/heart_rate.py`, fixtures `heart_rate.json`) `[SWIFT DONE]` (`HeartRateMetrics`, fixtures pass)

- **HRmax:** highest observed HR, spike-filtered `[OUR DESIGN]`: over every run of 2 consecutive
  workout samples whose spread is ≤ 3 bpm, take the run's minimum; HRmax = the largest such value.
  Fallback: Tanaka, Monahan & Seals 2001 (J Am Coll Cardiol 37:153–156), `HRmax = 208 − 0.7 × age`.
- **HRrest:** Apple `restingHeartRate` daily value (Apple Watch source only); 7-day rolling median.
- **HRR (heart rate reserve):** `HRmax − HRrest`. `%HRR = (HR − HRrest) / HRR` (Karvonen et al.
  1957), **clamped to [0, 1]**.
- **Biological sex** (for Banister constants) is an explicit app setting — it is not set in Health.
- **Day boundary / timezone:** OPEN. Prototype convention: a night belongs to the local date you
  woke up; sleep-window HRV is attributed to that date. Store timestamps in UTC + timezone.
  (The Today screen's "last night" — the sleep session ending most recently before noon — is a
  display rule, not this metric boundary.)

## Observed data characteristics (my export, 2026-12-09)

Sampling behaviour only — no health values are recorded here. Source: `research/notebooks/01_data_overview.ipynb`.
- ~5.5 months of Apple Watch data (from 2026-06-27). Rolling baselines longer than ~60 days have
  limited history so far.
- **HR:** ~5 s between samples inside workouts (incl. Bevel/Lyfta/Hevy strength sessions);
  outside workouts median ~2.5 min, ~4.5 min when sedentary. 39 gaps > 6 h (charging / not worn).
  → Workout TRIMP and per-set cost are feasible; all-day TRIMP is not (confirms §1).
- Apple Watch "Walking" workouts had almost no HR samples (median 500 s apart) → TRIMP must
  report "insufficient HR" rather than a near-zero value.
- **HRV:** one SDNN reading ≈ 60 s (~49 beats). Only ~30% of readings fall in the sleep window;
  per night: 0 (3%), 1 (15%), 2 (63%), 3+ (19%). Within-night SD of ln(SDNN) is about as large as
  night-to-night SD → a single night's value is mostly measurement noise; the 7-day rolling mean
  (§3) is essential, and no-sample nights must be handled.
- **Sleep:** Watch sleep on 80% of nights; 9 nights have unstaged "asleepUnspecified" segments.
  Other apps don't write sleep, so Apple Watch is the only sleep source.
- **RHR:** Apple daily value on 161/163 days (one stray Athlytic value → filter by source).
- **Workouts** come from several apps (Bevel, Lyfta, Hevy, Watch) with no overlaps so far; dedupe by
  time overlap anyway. **Steps** come from iPhone + Watch → never sum raw samples (use HealthKit
  statistics queries, which dedupe).
- **Biological sex is "not set"** in Health → Banister TRIMP needs it as an explicit app setting.

## 1. Training load — TRIMP  `[PYTHON DONE]` (`metrics/trimp.py`, fixtures `trimp.json`) — Banister and Edwards `[SWIFT DONE]` (`HeartRateMetrics.banisterTrimp` / `.edwardsTrimp`)

**Sources:** Banister EW 1991, "Modeling elite athletic performance", in *Physiological Testing of
Elite Athletes* (Human Kinetics), 403–424. Edwards S 1993, *The Heart Rate Monitor Book* (a book).
**Banister:** `TRIMP = Σ Δt(min) × x × a × e^(b × x)`, `x = %HRR`; `(a, b) = (0.64, 1.92)` men,
`(0.86, 1.67)` women. Verified against secondary sources (e.g. Polar, Firstbeat white papers).
**Edwards:** minutes in 50–60/60–70/70–80/80–90/90–100 %HRmax × weights 1/2/3/4/5
(lower-inclusive; ≥100% → 5; <50% → 0).
**Adaptation:** the original uses session-mean HR × duration. We integrate per interval between
consecutive samples, interval HR = mean of its two endpoint samples; intervals > 120 s are missing
data (not interpolated). Each result also returns `minutes_counted`; a workout whose HR covers
< 50% of its duration is flagged "insufficient HR" in the UI instead of showing a near-zero load.
**Daily strain = Σ Banister TRIMP of all workouts that day** (decided 2026-12-07). sRPE (§5) is
stored and shown separately, never summed into strain — **except (decided 2026-12-10)** as a
calibrated fallback for strength sessions without usable Watch HR (§1b). Non-workout activity is
excluded (HR every few minutes outside workouts).
**Validation (2026-12-09, notebook 02):** strength sessions score higher than my short runs, as
expected from duration; Edwards ≈ 2× Banister (expected scale difference). Female constants give a near-constant
+16% (ratio 1.10–1.24), so the sex setting changes scale, not shape. Flagging works: two Watch
walks with no HR and one 270-min Lyfta session left running (10% HR coverage) were caught.

## 1b. Strain score 0–100  `[OUR DESIGN]` `[PYTHON DONE]` (`metrics/scores.py`, fixtures `scores.json`)

Daily load L (TRIMP AU) → 0–100 against my own history:
`strain = min(100, 100 · ln(1 + L) / ln(1 + P95))`, P95 = 95th percentile (numpy "linear") of my
training-day loads (L > 0) over the previous 90 days, today excluded.
**Why:** Banister TRIMP grows exponentially with %HRR, so raw daily loads are right-skewed; a log
map makes doubling the load add a constant number of points, puts typical training days
mid-scale, and only my hardest ~5% of days reach 100. Personal reference so the scale means
"for me". (Commercial strain scores are also log-shaped, but our constants are our own.)
**Calibrating** until 14 training days exist in the window — the dial shows
"Calibrating — N more training days", never a guessed number.
**Strength sessions without usable HR** (HR coverage < 50%, or no Watch workout): their load is
k · sRPE (§5), where k is a least-squares fit through the origin of TRIMP on sRPE over my strength
sessions that have both (≥ 10 pairs; until then they add 0 and are flagged).

## 2. Acute vs chronic load — fitness-fatigue  `[PYTHON DONE]` (`metrics/load.py`, fixtures `load.json`)

**Sources:** Banister EW, Calvert TW, Savage MV, Bach T 1975, Aust J Sports Med 7:57–61;
Calvert TW et al. 1976, IEEE Trans Syst Man Cybern 6(2):94–102; normalized EWMA form as used in
Coggan's Performance Management Chart (CTL/ATL/TSB).
**Formula (decided 2026-12-07):**
`Fitness_t = Fitness_{t−1} + (load_t − Fitness_{t−1}) / τ1`, τ1 = 42 d
`Fatigue_t = Fatigue_{t−1} + (load_t − Fatigue_{t−1}) / τ2`, τ2 = 7 d
`Form_t = Fitness_{t−1} − Fatigue_{t−1}` (readiness going into day t).
`load_t` = daily strain (§1), one value per day, rest days = 0.
**Why not raw Banister:** `F_t = F_{t−1}·e^(−1/τ) + load_t` without gains k1/k2 makes Fitness ≈ 42×
and Fatigue ≈ 7× daily load at steady state, so Fitness − Fatigue is meaningless. 42/7 are PMC
conventions, not Banister's fitted values (nearer 45/15).
**Initialisation:** OPEN. Prototype seeds at 0, which makes the first ~6 weeks unreliable
(notebook 02 shows an artificial form of about −25 in the first month). Options: seed with the mean
load of the first 42 days, or hide fitness/form until 42 days of history exist.
**Related:** EWMA acute:chronic workload ratio (Williams et al. 2017, Br J Sports Med) — not implemented.
**Caveat to show in UI:** ACWR injury-prediction claims are contested (Impellizzeri et al. 2020) —
present as a load-trend indicator, not an injury predictor.
**Validation:** reacts as expected to my two training breaks (form rises, fatigue decays to ~0).

## 3. HRV baseline  `[PYTHON DONE]` (`metrics/hrv.py`, fixtures `hrv_baseline.json`)

**Sources:** Plews DJ, Laursen PB, Kilding AE, Buchheit M 2012, Eur J Appl Physiol 112(11):3729–3741;
Plews DJ et al. 2013, Sports Med 43(9):773–781; Buchheit M 2014, Front Physiol 5:73
("SWC = 0.5 × CV", citing Plews 2012).
**Formula:** `x = ln(HRV)`, one value per day. Rolling = mean of non-missing x over days [t−6, t]
(needs ≥ 3). Baseline = mean and sample SD (ddof 1) of daily x over the previous 60 days
[t−60, t−1], today excluded (needs ≥ 14). Normal range = baseline ± 0.5·SD. Flag −1/+1 when the
rolling mean is strictly outside the range. SD of ln values ≈ CV of raw values, so 0.5·SD(ln) is the
published 0.5 × CV. (Resolves the 2026-12-07 OPEN items: SD of *daily* values, 60-day window.)
**Adaptation:** Apple stores **SDNN** from ~60 s readings, not rMSSD. Daily value = mean ln(SDNN)
of readings inside that night's sleep window; nights without one are missing (no daytime fallback).
**Validation (notebook 02):** 28% of days fall outside the band. That is expected: SWC is a
"worthwhile change" threshold, not a noise band, and a 7-day mean of 1–3 short readings per night
is noisy. OPEN: require a persistence rule (e.g. ≥ 3 consecutive flagged days) before the UI
shows an alert.

## 4. Recovery score  `[OUR DESIGN]` `[PYTHON DONE — draft]` (`metrics/recovery.py`, fixtures `recovery.json`) — draft ported to Swift 2026-12-10, labelled "draft" in the app; OPEN fixes still pending

No single published composite. Built from published components:
- `z_hrv` = (last night's ln HRV − §3 baseline mean) / baseline SD
- `z_rhr` = −(today's RHR − mean) / SD over the previous 60 days (higher RHR = worse)
- `z_sleep` = min(0, (last night's hours − mean) / SD), previous 60 days (short sleep penalises;
  extra sleep earns no credit)
Each z clamped to ±3. `score = 100 · Φ(Σ wᵢ zᵢ / Σ wᵢ)`, Φ = standard normal CDF, equal weights;
missing components dropped and weights renormalised. Store every component and weight per day.
**Draft findings (notebook 02):** the sleep cap pulls the typical score slightly below 50. z_hrv and z_rhr are
almost uncorrelated (r ≈ −0.08), so nightly SDNN carries little signal next to RHR. During a likely
illness week, RHR rose sharply while ln SDNN *also* rose, which is physiologically implausible for
genuine recovery (irregular beats / artefacts inflate SDNN). HRV therefore pulled the score up on
sick days. OPEN before Phase 5: (a) an HRV/RHR disagreement guard, (b) a robust baseline
(median/MAD, so illness weeks don't widen the SD), (c) treat sub-3-h "nights" as missing sleep
data, not short sleep.
**Validation:** compare against how I feel (journal rating) and optionally Bevel's score
(black-box comparison only).

## 4b. Sleep score (% of need)  `[OUR DESIGN]` `[PYTHON DONE]` (`metrics/scores.py`)

`need = max(420 min, median asleep minutes of my previous 60 nights)`; nights < 3 h count as
missing (watch off), not short sleep. The 7 h floor is the AASM/SRS adult consensus (Watson NF et
al. 2015, Sleep 38(6):843–844: ≥ 7 h for adults 18–60), so chronic short sleep can't redefine
"enough". `sleep score = 100 · asleep / need` (not capped; the dial fills to 100).
Night = the Apple Watch session ending most recently before noon (same rule as Today).
**Calibrating** until 14 valid nights exist.

**Today status line (display rules, `[OUR DESIGN]`):** built from the same inputs, no AI. Parts in
order: HRV vs band ("HRV below/above your normal range" when the 7-day ln-HRV is outside the §3
band), RHR vs 60-day baseline ("RHR +4 bpm" when |Δ| ≥ 3 bpm), sleep vs need ("short on sleep"
when < 85%), then advice from recovery: < 34 "take it easier today", 34–66 "train as planned, keep
intensity in check", ≥ 67 "good day to push". Calibrating inputs are left out of the sentence.

## 5. Session RPE (strength load)  `[PYTHON DONE]` (`metrics/load.py`, fixtures `load.json`)

**Source:** Foster C et al. 2001, J Strength Cond Res 15(1):109–115.
`sRPE load (AU) = CR-10 session RPE × duration (min)`. Asked ~30 min after the session (verified:
Foster's protocol, to avoid the last minutes dominating the rating). App: notification ~30 min after
the session ends, with an in-app fallback if missed. Inputs validated: RPE 0–10, duration ≥ 0.
**Use:** separate "strength load" trend. Not added to daily strain (§1) — different scale (decided 2026-12-07).
**Note:** session RPE uses the CR-10 scale; per-set RPE in the strength logger is the RIR-based RPE
scale (Zourdos et al. 2016). They are different scales — label them distinctly in the UI.

## 6. Per-set physiological cost  `[OUR DESIGN]` `[PYTHON DONE]` (`metrics/set_cost.py`, fixtures `set_cost.json`) `[SWIFT DONE]` (`SetCost`, `HeartRateMetrics.hrr60`)

Built from: %HRR (Karvonen), TRIMP-style integration (§1), and heart rate recovery
(Cole CR et al. 1999, N Engl J Med 341(18):1351–1357: drop from peak-exercise HR to 1 min after
stopping a graded test; ≤ 12 bpm abnormal — verified).
Per set window = set start → min(next set start, set end + 120 s):
- `rise = peakHR(window) − meanHR(baseline window before set)`
- `cost = ∫ max(0, %HRR(t) − %HRR_baseline) dt`
- `hrr60 = peakHR − HR(peak + 60 s)`; HR at peak + 60 s linearly interpolated between the two
  bracketing samples (must be ≤ 15 s apart and inside the window); null otherwise.
- Fatigue drift: cost of set n / cost of set 1 for identical load×reps; null if set-1 cost is below a floor.
**Requires** an Apple Workout (or our Watch app) running during lifting — that's when HR is sampled
~every 5 s. **Resolved 2026-12-10 `[OUR DESIGN]`:** baseline = mean HR in the 30 s before the set
(≥ 2 samples); drift floor = 0.05 HRR·min (no drift if set 1's cost is smaller). Cost unit = HRR·min
(fraction of HR reserve × minutes); interval %HRR = mean of its two endpoints, like §1. The window
ends at the next set's start, or its end if it has no start.
**Data quality** (a set gets "—" and a reason, never a number): no start time (only "Start set"
records one — never guessed); sparse HR (< 3 samples in the window, none during the set, or a gap
> 30 s); no baseline (< 2 samples in the 30 s before); implausible jump (≥ 25 bpm between samples
≤ 10 s apart, optical artefact).
**Session matching:** the Apple Health strength workout (traditional/functional strength or core)
overlapping the session most, if it covers ≥ 30% of the shorter of the two; its UUID is stored.
HRrest = 7-day median of Apple resting HR before the session; HRmax = observed (spike-filtered,
last 365 days, cached a week), else Tanaka from my date of birth.
**Validation on my export (2026-12-10, sampling only):** strength-workout HR from my Watch is
sampled every 5 s (median; 95th percentile 9 s; gaps > 30 s almost never), so the 30 s / 3-sample
thresholds fit. Synthetic 45 s set windows over 36 real workouts: 77% usable, 14% sparse (around
pauses), 7% flagged as spikes, 1% without baseline. Real set timestamps (app + Watch workout) are
still needed to validate the values themselves.
**Known limits:** HR lags effort; heavy low-rep sets barely raise HR; wrist optical HR is noisy
during gripping. A short rest leaves HR elevated, which raises the baseline and lowers rise and
cost — compare drift only between sets with similar rest. Label as "cardio cost", keep RPE
alongside.
**Session load:** HR-TRIMP (§1, Banister over the matched Apple workout) and sRPE (§5) are shown
side by side; sRPE is never added to strain (§1).

## 7. Velocity-based training  `[DRAFT, PHASE 10]`

**Sources:** González-Badillo & Sánchez-Medina 2010 (load–velocity relationship);
Sánchez-Medina & González-Badillo 2011 (velocity loss as fatigue indicator);
Pareja-Blanco et al. 2017 (velocity loss within a set).
Estimate rep mean velocity from Watch accelerometer on movements where wrist tracks the bar.
Velocity loss % within set → proximity to failure.

## 8. VO2 max  `[DRAFT]`

Primary: Apple's `vo2Max` samples (treat as estimate). TODO: cite specific Apple Watch VO2 max
validation studies before claiming accuracy in the UI.
Secondary cross-check: Uth et al. 2004, `VO2max ≈ 15.3 × HRmax / HRrest` (derived in trained men;
weak for individuals, especially with an age-predicted HRmax).

## 9. Strength metrics  (e1RM `[PYTHON DONE]`, `metrics/strength.py`, fixtures `strength.json`)

- e1RM: Epley `w × (1 + reps/30)` (Epley B 1985, *Poundage Chart*, Boyd Epley Workout — a coaching
  chart, not a peer-reviewed study); Brzycki `w × 36 / (37 − reps)` (Brzycki M 1993, J Phys Educ
  Recreat Dance 64(1):88–90 — practitioner article). Both agree exactly at 10 reps. Only for
  reps ≤ 10 (else nil); reps = 1 → e1RM = w.
- Weekly hard sets per muscle (primary = 1, secondary = 0.5) `[DRAFT]`. Dose-response evidence:
  Schoenfeld, Ogborn & Krieger 2017 (J Sports Sci 35(11):1073–1082). Fractional 0.5 counting:
  Pelland JC et al., "The resistance training dose-response: meta-regressions exploring the effects
  of weekly volume and frequency on muscle hypertrophy and strength gain", Sports Med 2026;
  56(2):481–505 (preprint SportRxiv 2024) — verified; "fractional" was the best-supported method.
  "Volume landmarks" (MEV/MAV/MRV) are a Renaissance Periodization coaching framework, not
  peer-reviewed — don't present them as science. OPEN: define "hard set" (e.g. working set, RIR ≤ 4).
  **Implemented (Swift, `WillToTrackAlgorithms/MuscleVolume`, 2026-12-10)** for the muscle map: a
  set counts if ticked and not a warm-up (no RIR filter yet — the OPEN item above); primary muscles
  +1, secondary +0.5. Radar chart roll-up `[OUR DESIGN]`: the 20 muscles group into 10 spokes
  (Chest; Shoulders = 3 delts; Triceps; Biceps = biceps + forearms; Back = lats, upper back, traps,
  lower back, neck; Core = abs + obliques; Glutes = glutes + abductors; Hamstrings; Quads = quads +
  adductors; Calves); a set counts once per spoke (1 if any primary muscle is in it, else 0.5).
  Week = Monday–Sunday local. Swift-only for now: it counts app-logged sets (nothing in the Health
  export to prototype on); port to Python with fixtures if it becomes an input to another metric.
- Progression hint `[OUR DESIGN]` `[DRAFT]`: double progression (rep range → add load) using RPE/RIR.
- e1RM Epley/Brzycki ported to Swift (`StrengthMetrics`, 2026-12-21) — matches `strength.json`.

## 9b. Personal records  `[OUR DESIGN]` `[SWIFT DONE]` (`WillToTrackAlgorithms/PersonalRecords`)

No published method — counting rules over my own logged sets (app data only, nothing in the
Health export to prototype on, so Swift-only like the muscle map; unit-tested).
- Kinds per exercise: **heaviest weight** (reps ≥ 1; assisted: least assistance), **best e1RM**
  (Epley, reps ≤ 10, §9), **most reps at a weight** (per weight, 0.01 kg), **best set volume**
  (kg × reps), **longest hold** (timed exercises), **best session volume** (Σ kg × reps of the
  exercise's working sets in one workout). Bodyweight sets (0 kg) only have "most reps".
- A PR = a workout's best for a kind is **strictly greater** than the best of all **earlier**
  workouts. One PR per kind (per weight for reps) per workout: old → new.
- **Warm-ups never count.** The **first workout** with an exercise is a baseline (no PRs); a kind
  with no earlier value is a baseline for that kind (e.g. reps at a weight never done before).
- Only sets logged under the exercise's current tracking type count.
- Recomputed from the whole history on every set change (complete, edit, delete, finish, Watch
  sync, deleting a workout) — editing an old workout fixes every PR after it.

## 9c. Trophies  `[OUR DESIGN]` `[SWIFT DONE]` (`WillToTrackAlgorithms/Milestones`)

Motivational milestones, not science; no strength standard is implied.
- First workout; 10 / 50 / 100 / 250 / 500 workouts (finished).
- Weekly streak 4 / 8 / 12 / 26 / 52: consecutive Monday-start weeks with ≥ 1 finished workout.
- Lifetime volume 10 t / 50 t / 100 t / 250 t / 500 t / 1 000 t (kg × reps of working sets).
- Bodyweight ratios (only if I enter bodyweight; uses the current value): heaviest **actual** set
  (≥ 1 rep, not e1RM) ≥ ratio × bodyweight — bench 1 / 1.25 / 1.5×, squat 1.5 / 2×, deadlift 2 /
  2.5×, overhead press 0.75 / 1×. Lifts = a fixed list of barbell library exercises
  (`Milestones.Lift.names`).

## 10. Journal insights  `[OUR DESIGN, standard stats]` `[PYTHON DONE]` (`metrics/journal.py`, fixtures `journal.json`) — Swift `WillToTrackAlgorithms/JournalStats` matches the fixtures

Difference in next-day metric means (yes vs no) with a **block bootstrap** 95% CI (daily data is
autocorrelated, so a plain Welch interval is too narrow). Minimum n = 10 per group.
Show n and CI always. Fixed list of outcomes (HRV, RHR, sleep duration, deep sleep, recovery).
Show a multiple-comparisons caveat (many items × 5 outcomes) and note that confounders
(e.g. weekends) are not controlled.

Implementation (2026-12-10):
- Moving block bootstrap (Künsch HR 1989, Ann Stat 17(3):1217–1241): days in date order; each of
  2,000 resamples concatenates ⌈n/L⌉ blocks of L = 7 consecutive days (L = min(7, n)) with uniformly
  drawn starts, truncated to n; statistic = mean(yes) − mean(no); resamples with an empty group are
  skipped; 95% CI = 2.5th/97.5th percentiles (numpy "linear"). L = 7 and B = 2,000 are `[OUR DESIGN]`
  (weekly structure). Random draws: SplitMix64 (Steele, Lea & Flood 2014), seed 1, identical in
  Python and Swift so intervals are reproducible.
- Only days I answered count (an unanswered day is not "no"). Outcomes are measured the next
  morning: mean HRV SDNN during the Apple Watch sleep session ending that morning, that day's
  resting HR, that night's asleep and deep minutes (longest session ending that morning, 3 h gap
  rule). Recovery joins after Phase 5.
- Yes/no split (resolves the OPEN item): yes/no items as answered; time items yes at/after a cutoff
  I set per item (defaults last meal 22:00, caffeine 14:00; times before 05:00 count as late); amount
  items yes if more than a threshold (default 0); ratings yes if ≥ threshold (default 4). Notes and
  creatine are never compared (creatine: consistency only — effects build over weeks).
- Streak = consecutive logged days ending today (or yesterday if today isn't logged yet);
  consistency = logged days ÷ days since the item was added (and over the last 30 days).

## 11. Structured cardio (zones, intervals, splits)  `[PYTHON DONE]` (`metrics/cardio.py`, fixtures `cardio.json`) `[SWIFT DONE]` (`CardioMetrics`)

**HR zones — Karvonen et al. 1957** (Ann Med Exp Biol Fenn 35:307–315), heart-rate-reserve method:
`zone lower edge (bpm) = HRrest + f × (HRmax − HRrest)`, `f = 0.5 / 0.6 / 0.7 / 0.8 / 0.9` for
zones 1–5 (zone 5 tops out at HRmax). HRmax/HRrest = shared inputs (observed HRmax or Tanaka; 7-day
median RHR). **[OUR DESIGN — boundary choice]:** no single published 5-zone %HRR scheme exists for
training zones (ACSM's %HRR bands — Garber et al. 2011, MSSE 43:1334–1359 — are intensity
categories for health prescription: < 30 / 30–39 / 40–59 / 60–89 / ≥ 90 %). We borrow Edwards'
decile edges (which he defined on %HRmax) and apply them to %HRR. Every edge can be overridden in
Settings ▸ Heart rate zones (stored as bpm).
**Time in zone:** same per-interval integration as TRIMP §1 (interval HR = mean of its endpoints,
gaps > 120 s are missing data); zones are lower-inclusive; below zone 1 is its own bin.
**Targets sent to the Watch:** zones are converted to bpm ranges when the plan is sent
(WorkoutKit `HeartRateRangeAlert`), so the Watch alerts on *our* zones — not Apple's zone numbers,
which use Apple's own boundaries. Changing zones later does not change a plan already sent.
**Presets** (starting points; every step is editable):
- *Zone 2, 40 min* — one 40-min step in our zone 2.
- *Norwegian 4×4* — Helgerud et al. 2007 (Med Sci Sports Exerc 39:665–671): 10-min warm-up,
  4 × (4 min at 90–95 % HRmax + 3 min active recovery ≈ 70 % HRmax), open cool-down. Work steps get
  a 90–95 % HRmax bpm alert; warm-up/recovery have no alert (the paper gives a point, not a range).
- *Tempo 20 min* — Daniels' Running Formula (3rd ed., 2014) threshold run: 20 min at 88–92 % HRmax,
  10-min warm-up, open cool-down.
- *6 × 1 km* — Daniels "I" (VO2max) reps: 1 km at 97–100 % HRmax with 3-min jog recoveries
  (Daniels: recoveries equal to or slightly shorter than the rep), 10-min warm-up, open cool-down.
  Short reps rarely reach the HR target — switch the work step to a pace target once you know your pace.
**Splits:** per km from Apple's distance samples for that workout (distance spread evenly within
each sample), time = elapsed minus pauses; a final partial split is shown with its distance.
**HRR60:** Apple's Cardio Recovery value (`heartRateRecoveryOneMinute`) recorded after the workout
when present; otherwise §6 `hrr60` (Cole et al. 1999) on the workout's samples; otherwise "not
available" (the Watch samples HR every few minutes once a workout ends).
**Interval boundaries [OUR DESIGN]:** the Watch's segment events are km splits, not steps (checked
on my export 2026-12-11), so each step's window is rebuilt from the plan: time goals = active
seconds (pauses excluded), distance goals = when the workout's cumulative distance reaches the
goal, an open last step runs to the end. After an open step in the middle (or once the workout has
ended) the remaining steps are "not aligned". Skipping a step on the Watch shifts everything after
it — the screen says "reconstructed from the plan".
**Did I hit the target? [OUR DESIGN]:** HR target — skip the first `min(90 s, ⅓ of the step)`
(HR needs time to reach a new level; a 4-min interval is judged on its last 2 min 40 s), then the
fraction of HR time inside the range (an HR interval counts where its midpoint falls); **hit = ≥ 50 %**
of the scored time in range; no verdict when HR covers < 50 % of the scored window. Below/above
fractions are shown too. Pace target — mean pace (active seconds ÷ km) over the step inside the
range = hit; no verdict under 50 m.
**Daily strain / double counting [OUR DESIGN]:** strain counts each Apple Health workout once (by
UUID); the cardio analysis is display-only and never adds load. If two apps record the same
session, the workout with better HR coverage (then longer, then earlier) is counted; another
workout with ≥ 50 % of its time inside an already-counted one is a duplicate (0, labelled
"overlap"), and smaller overlaps are excluded from its HR so shared minutes count once. My export
(2026-12-11): 44 workouts from 4 sources, **0 overlapping pairs** — the rule is a safeguard.
**Validation plan:** after a real 4×4 on the Watch, compare our zone minutes with the Workout
app's zone screen (same bpm edges if I copy ours into Watch settings) and our km splits with Apple's.

## 12. Widget display rules  `[OUR DESIGN]` `[SWIFT DONE]` (`WidgetSnapshot`, `RoutineTiming`, `WidgetTimelinePlan`)

Not health metrics — presentation rules over my own app data (routines, workouts), which the
Python research code never sees, so they are implemented in Swift only and unit-tested there.
- **Stale:** widgets say "updated N h ago" once the scores haven't been recomputed from Health for
  3 h, and label an earlier day's scores as such after midnight.
- **Today's routine:** the routine I already did today; else the next one in My Routines order after
  the last routine I did (wrapping); else the first.
- **Usual start time:** median minute-of-day of finished workouts on the same weekday in the last
  8 weeks (≥ 2 of them), else of all finished workouts in the last 8 weeks (≥ 3), else unknown.
- **Smart Stack relevance:** score 1 from 60 min before to 30 min after the usual start (if today's
  routine isn't done yet), 0.1 otherwise.

