"""ln-HRV baseline with smallest-worthwhile-change band (ALGORITHMS.md §3)."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np

ROLLING_DAYS = 7
ROLLING_MIN_DAYS = 3
BASELINE_DAYS = 60
BASELINE_MIN_DAYS = 14
SWC_FACTOR = 0.5


@dataclass(frozen=True)
class HrvBaseline:
    rolling_mean: np.ndarray  # 7-day mean of daily ln(HRV), NaN if < ROLLING_MIN_DAYS values
    baseline_mean: np.ndarray  # mean of daily ln(HRV) over the previous BASELINE_DAYS days
    baseline_sd: np.ndarray
    lower: np.ndarray  # baseline_mean − SWC_FACTOR·sd
    upper: np.ndarray
    flag: np.ndarray  # −1 below band, +1 above, 0 inside, 0 also when undefined


def _window_stat(x: np.ndarray, end_exclusive: int, days: int, min_days: int, fn):
    w = x[max(0, end_exclusive - days) : end_exclusive]
    w = w[~np.isnan(w)]
    return fn(w) if w.size >= min_days else np.nan


def hrv_baseline(
    daily_ln_hrv,
    rolling_days: int = ROLLING_DAYS,
    rolling_min_days: int = ROLLING_MIN_DAYS,
    baseline_days: int = BASELINE_DAYS,
    baseline_min_days: int = BASELINE_MIN_DAYS,
    swc_factor: float = SWC_FACTOR,
) -> HrvBaseline:
    """7-day rolling ln(HRV) compared with a personal baseline ± SWC band.

    Sources: Plews DJ, Laursen PB, Kilding AE, Buchheit M. Heart rate variability in elite
    triathletes, is variation in variability the key to effective training? Eur J Appl Physiol.
    2012;112(11):3729-3741. Plews DJ et al. Training adaptation and heart rate variability in
    elite endurance athletes: opening the door to effective monitoring. Sports Med.
    2013;43(9):773-781. Buchheit M. Monitoring training status with HR measures: do all roads
    lead to Rome? Front Physiol. 2014;5:73 (SWC = 0.5 × within-athlete CV).

    Input: one ln(HRV) value per consecutive day, NaN where no measurement.
    rolling_mean_t = mean of non-NaN values in days [t−6, t].
    baseline over days [t−N, t−1] (excludes today): mean and sample SD (ddof=1) of daily values.
    Band = mean ± 0.5·SD. SD of ln values ≈ CV of raw values, so this matches 0.5 × CV.
    Window lengths and minimum counts are our provisional choices (see ALGORITHMS.md §3).
    """
    x = np.asarray(daily_ln_hrv, dtype=float)
    n = x.size
    roll, mean, sd = np.full(n, np.nan), np.full(n, np.nan), np.full(n, np.nan)
    sample_sd = lambda w: float(np.std(w, ddof=1))
    for t in range(n):
        roll[t] = _window_stat(x, t + 1, rolling_days, rolling_min_days, np.mean)
        mean[t] = _window_stat(x, t, baseline_days, baseline_min_days, np.mean)
        sd[t] = _window_stat(x, t, baseline_days, max(baseline_min_days, 2), sample_sd)
    lower, upper = mean - swc_factor * sd, mean + swc_factor * sd
    flag = np.zeros(n, dtype=int)
    valid = ~np.isnan(roll) & ~np.isnan(lower)
    flag[valid & (roll < lower)] = -1
    flag[valid & (roll > upper)] = 1
    return HrvBaseline(roll, mean, sd, lower, upper, flag)
