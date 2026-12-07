# ALGORITHMS.md — research-backed metric spec

Rule: every metric below must have **Source → Formula → Our adaptation → Inputs → Validation**.
Python implementation first (`research/`), Swift port second, golden fixtures must match.
Status tags: `[DRAFT]` `[PYTHON DONE]` `[SWIFT DONE]` `[OUR DESIGN]` (no single published method).

Claude: before implementing any metric, verify the citation details and formula against the
original paper or a reliable secondary source, and fix this file if anything here is wrong.

---

## Shared inputs

- **HRmax:** prefer highest observed HR in a hard effort (from workout history, outlier-filtered).
  Fallback: Tanaka et al. 2001, `HRmax = 208 − 0.7 × age`.
- **HRrest:** Apple `restingHeartRate` daily value; use 7-day rolling median for stability.
- **HRR (heart rate reserve):** `HRmax − HRrest`. `%HRR = (HR − HRrest) / HRR`.

## 1. Training load — TRIMP  `[DRAFT]`

**Sources:** Banister 1991 (exponential TRIMP); Edwards 1993 (zone TRIMP).
**Banister:** `TRIMP = Σ Δt(min) × ΔHRr × 0.64 × e^(1.92 × ΔHRr)` (men; women 0.86 and 1.67),
where `ΔHRr = %HRR` of each HR sample interval.
**Edwards:** minutes in 50–60/60–70/70–80/80–90/90–100 %HRmax × weights 1/2/3/4/5.
**Adaptation:** HealthKit HR samples are irregular → integrate over sample intervals, cap gaps
(>2 min gap = no data, don't interpolate). Compute both; choose Banister as primary.
**Validation:** sanity-check zone-2 run vs interval session vs lifting session from my history.

## 2. Acute vs chronic load — fitness-fatigue  `[DRAFT]`

**Source:** Banister impulse-response model (Banister et al. 1975; Calvert et al. 1976).
**Formula:** `Fitness_t = Fitness_{t−1}·e^(−1/τ1) + load_t`; `Fatigue_t` same with τ2.
Common defaults τ1 ≈ 42 d, τ2 ≈ 7 d. Form = Fitness − Fatigue.
**Related:** EWMA acute:chronic workload ratio (Williams et al. 2017).
**Caveat to show in UI:** ACWR injury-prediction claims are contested (Impellizzeri et al. 2020) —
present as a load-trend indicator, not an injury predictor.
**Validation:** plot against my training history; check it reacts sensibly to deload weeks.

## 3. HRV baseline  `[DRAFT]`

**Sources:** Plews et al. 2012/2013; Buchheit 2014 (log-transformed HRV, rolling averages,
smallest worthwhile change).
**Formula:** `x = ln(HRV)`. Today's value = 7-day rolling mean of x. Baseline = 30–60 day rolling
mean ± SD. Normal range = baseline ± 0.5·SD (SWC). Flag days outside range.
**Adaptation:** Apple stores **SDNN**, not rMSSD (most literature uses rMSSD). Use ln(SDNN),
prefer samples recorded during sleep/overnight for consistency. Document this deviation.
**Validation:** check day-to-day CV of my ln(SDNN); compare flagged days vs journal (illness, alcohol).

## 4. Recovery score  `[OUR DESIGN]`

No single published composite. Build from published components:
HRV z-score vs baseline (§3) + resting HR deviation vs baseline + sleep duration/consistency vs my
norm. Map to 0–100. Weights must be documented and tunable; start equal-weighted.
**Validation:** compare against how I feel (journal rating) and optionally Bevel's score
(black-box comparison only).

## 5. Session RPE (strength load)  `[DRAFT]`

**Source:** Foster et al. 2001. `sRPE load = CR-10 session RPE × duration (min)`.
Asked ~10–30 min after the session (per literature).
**Use:** strength-session load where HR-based TRIMP underestimates effort.

## 6. Per-set physiological cost  `[OUR DESIGN]`

Built from: %HRR (Karvonen), TRIMP-style integration (§1), and heart rate recovery
(Cole et al. 1999, HR drop 1 min post-exercise).
Per set window = set start → next set start (or set end + 120 s):
- `rise = peakHR(window) − meanHR(10 s before set)`
- `cost = ∫ max(0, %HRR(t) − %HRR_baseline) dt`
- `hrr60 = peakHR − HR(peak + 60 s)`
- Fatigue drift: cost of set n / cost of set 1 for identical load×reps.
**Known limits:** HR lags effort; heavy low-rep sets barely raise HR; wrist optical HR is noisy
during gripping. Label as "cardio cost", keep RPE alongside.

## 7. Velocity-based training  `[DRAFT, PHASE 10]`

**Sources:** González-Badillo & Sánchez-Medina 2010 (load–velocity relationship);
Pareja-Blanco et al. 2017 (velocity loss within a set).
Estimate rep mean velocity from Watch accelerometer on movements where wrist tracks the bar.
Velocity loss % within set → proximity to failure.

## 8. VO2 max  `[DRAFT]`

Primary: Apple's `vo2Max` samples (validated against lab tests in some studies; treat as estimate).
Secondary cross-check: Uth et al. 2004, `VO2max ≈ 15.3 × HRmax / HRrest`.

## 9. Strength metrics  `[DRAFT]`

- e1RM: Epley `w × (1 + reps/30)`; Brzycki as alternate. Only for reps ≤ 10.
- Weekly hard sets per muscle (primary = 1, secondary = 0.5) — volume landmark literature
  (e.g. Schoenfeld et al. 2017 dose-response meta-analysis).
- Progression hint `[OUR DESIGN]`: double progression (rep range → add load) using RPE/RIR.

## 10. Journal insights  `[OUR DESIGN, standard stats]`

Difference in next-day metric means (yes vs no), Welch's t-interval or bootstrap 95% CI,
minimum n = 10 per group. Show n and CI always. No p-hacking: fixed list of outcomes
(HRV, RHR, sleep duration, deep sleep, recovery).
