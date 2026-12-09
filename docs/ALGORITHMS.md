# ALGORITHMS.md — research-backed metric spec

Rule: every metric below must have **Source → Formula → Our adaptation → Inputs → Validation**.
Python implementation first (`research/`), Swift port second, golden fixtures must match.
Status tags: `[DRAFT]` `[PYTHON DONE]` `[SWIFT DONE]` `[OUR DESIGN]` (no single published method).

Claude: before implementing any metric, verify the citation details and formula against the
original paper or a reliable secondary source, and fix this file if anything here is wrong.
Items marked **OPEN** must be decided (and recorded in DECISIONS.md) before that metric is implemented.

---

## Shared inputs

- **HRmax:** prefer highest observed HR in a hard effort (from workout history, outlier-filtered).
  Fallback: Tanaka et al. 2001, `HRmax = 208 − 0.7 × age`.
  OPEN: outlier filter for optical HR spikes (e.g. require ≥N consecutive samples near the peak).
- **HRrest:** Apple `restingHeartRate` daily value; use 7-day rolling median for stability.
- **HRR (heart rate reserve):** `HRmax − HRrest`. `%HRR = (HR − HRrest) / HRR`, **clamped to [0, 1]**.
- **Day boundary / timezone:** OPEN. Must define which calendar date a night's sleep and the next
  morning's HRV/RHR belong to, and how timezone changes are handled. Store all timestamps in UTC
  plus the local timezone identifier.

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

## 1. Training load — TRIMP  `[DRAFT]`

**Sources:** Banister 1991 (exponential TRIMP); Edwards 1993 (zone TRIMP — a book,
*The Heart Rate Monitor Book*, not a paper).
**Banister:** `TRIMP = Σ Δt(min) × ΔHRr × 0.64 × e^(1.92 × ΔHRr)` (men; women 0.86 and 1.67),
where `ΔHRr = %HRR` of each HR sample interval.
**Edwards:** minutes in 50–60/60–70/70–80/80–90/90–100 %HRmax × weights 1/2/3/4/5.
**Adaptation:** Banister's original uses session-average HR × duration; we integrate per sample
interval (documented deviation). HealthKit HR samples are irregular → integrate over sample
intervals, cap gaps (>2 min gap = no data, don't interpolate). Compute both; Banister is primary.
**Daily strain = Σ Banister TRIMP of all workouts that day** (decided 2026-12-07). sRPE (§5) is
stored and shown separately, never summed into strain. Daily non-workout activity is excluded for
now: outside workouts Apple Watch samples HR only every few minutes, so the 2-min gap rule would
discard most of it.
**Validation:** sanity-check zone-2 run vs interval session vs lifting session from my history.

## 2. Acute vs chronic load — fitness-fatigue  `[DRAFT]`

**Sources:** Banister impulse-response model (Banister et al. 1975; Calvert et al. 1976);
normalized EWMA form as popularised by Coggan's Performance Management Chart (CTL/ATL/TSB).
**Formula (decided 2026-12-07 — normalized EWMA):**
`Fitness_t = Fitness_{t−1} + (load_t − Fitness_{t−1}) / τ1`, τ1 = 42 d
`Fatigue_t = Fatigue_{t−1} + (load_t − Fatigue_{t−1}) / τ2`, τ2 = 7 d
`Form_t = Fitness_{t−1} − Fatigue_{t−1}` (yesterday's values, so today's session doesn't change today's form).
`load_t` = daily strain (§1). Both series are on the same scale as daily load, so Form is interpretable.
**Why not raw Banister:** `F_t = F_{t−1}·e^(−1/τ) + load_t` without gains k1/k2 makes Fitness ≈ 42×
and Fatigue ≈ 7× daily load at steady state, so Fitness − Fatigue is meaningless. Individual
gains can't be fitted without performance tests. 42/7 are PMC conventions, not Banister's fitted
values (his fits were nearer 45/15).
**Initialisation:** seed both with the mean daily load of the first 42 days of data (OPEN: confirm).
**Related:** EWMA acute:chronic workload ratio (Williams et al. 2017).
**Caveat to show in UI:** ACWR injury-prediction claims are contested (Impellizzeri et al. 2020) —
present as a load-trend indicator, not an injury predictor.
**Validation:** plot against my training history; check it reacts sensibly to deload weeks.

## 3. HRV baseline  `[DRAFT]`

**Sources:** Plews et al. 2012 (Eur J Appl Physiol) / 2013 (Sports Med); Buchheit 2014 (Front
Physiol) — log-transformed HRV, rolling averages, smallest worthwhile change.
**Formula:** `x = ln(HRV)`. Today's value = 7-day rolling mean of x. Baseline = rolling mean ± SD
over N days. Normal range = baseline ± 0.5·SD (SWC). Flag days outside range.
**Adaptation:** Apple stores **SDNN** from sporadic ~1-min readings, not rMSSD (most literature uses
rMSSD). Use ln(SDNN), prefer samples recorded during sleep for consistency. Document this deviation.
**OPEN (decide in Phase 5 from real data):** N (30 vs 60 days); whether SD is of daily values or of
7-day means; how to aggregate multiple overnight samples (mean vs median); handling nights with no
sample; minimum days before a baseline is shown.
**Validation:** check day-to-day CV of my ln(SDNN); compare flagged days vs journal (illness, alcohol).

## 4. Recovery score  `[OUR DESIGN]`

No single published composite. Build from published components:
HRV z-score vs baseline (§3) + resting HR deviation vs baseline + sleep duration/consistency vs my
norm. Map to 0–100. Weights must be documented and tunable; start equal-weighted.
Store every component and weight per day so the UI can explain the score.
**OPEN:** RHR baseline window; definition of sleep consistency (e.g. SD of sleep midpoint over 7 d);
z → 0–100 mapping (e.g. normal CDF, clamped).
**Validation:** compare against how I feel (journal rating) and optionally Bevel's score
(black-box comparison only).

## 5. Session RPE (strength load)  `[DRAFT]`

**Source:** Foster et al. 2001. `sRPE load = CR-10 session RPE × duration (min)`.
Asked ~30 min after the session (Foster's protocol). App: notification ~30 min after the session
ends, with an in-app fallback if missed.
**Use:** separate "strength load" trend. Not added to daily strain (§1) — different scale (decided 2026-12-07).
**Note:** session RPE uses the CR-10 scale; per-set RPE in the strength logger is the RIR-based RPE
scale (Zourdos et al. 2016). They are different scales — label them distinctly in the UI.

## 6. Per-set physiological cost  `[OUR DESIGN]`

Built from: %HRR (Karvonen), TRIMP-style integration (§1), and heart rate recovery
(Cole et al. 1999, HR drop 1 min post-exercise).
Per set window = set start → min(next set start, set end + 120 s):
- `rise = peakHR(window) − meanHR(baseline window before set)`
- `cost = ∫ max(0, %HRR(t) − %HRR_baseline) dt`
- `hrr60 = peakHR − HR(peak + 60 s)`; null if the window ends before peak + 60 s.
- Fatigue drift: cost of set n / cost of set 1 for identical load×reps; null if set-1 cost is below a floor.
**Requires** an Apple Workout (or our Watch app) running during lifting — that's when HR is sampled
~every 5 s. **OPEN:** baseline window length (10 s = only 1–2 samples; likely 20–30 s); drift floor.
**Known limits:** HR lags effort; heavy low-rep sets barely raise HR; wrist optical HR is noisy
during gripping. Label as "cardio cost", keep RPE alongside.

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

## 9. Strength metrics  `[DRAFT]`

- e1RM: Epley `w × (1 + reps/30)`; Brzycki `w × 36 / (37 − reps)` as alternate. Only for reps ≤ 10;
  reps = 1 → e1RM = w.
- Weekly hard sets per muscle (primary = 1, secondary = 0.5). Dose-response evidence: Schoenfeld,
  Ogborn & Krieger 2017. Fractional (0.5) counting follows Pelland et al. 2024 (verify publication
  status). "Volume landmarks" (MEV/MAV/MRV) are a Renaissance Periodization coaching framework, not
  peer-reviewed — don't present them as science. OPEN: define "hard set" (e.g. working set with RIR ≤ 4).
- Progression hint `[OUR DESIGN]`: double progression (rep range → add load) using RPE/RIR.

## 10. Journal insights  `[OUR DESIGN, standard stats]`

Difference in next-day metric means (yes vs no) with a **block bootstrap** 95% CI (daily data is
autocorrelated, so a plain Welch interval is too narrow). Minimum n = 10 per group.
Show n and CI always. Fixed list of outcomes (HRV, RHR, sleep duration, deep sleep, recovery).
Show a multiple-comparisons caveat (many items × 5 outcomes) and note that confounders
(e.g. weekends) are not controlled. OPEN: yes/no split threshold for time-of-day items
(e.g. caffeine after 14:00).
