"""Day-by-day series for daily_metrics (ALGORITHMS.md §1b, §2, §3, §4, §4b): one pure function so
the iOS DailyMetricsPipeline (WillToTrackAlgorithms.DailySeries) can be checked against fixtures.
"""

from __future__ import annotations

import math

import numpy as np

from willtotrack_research.metrics.hrv import BASELINE_DAYS, BASELINE_MIN_DAYS, hrv_baseline
from willtotrack_research.metrics.load import fitness_fatigue
from willtotrack_research.metrics.recovery import recovery_score, z_score
from willtotrack_research.metrics.scores import (
    SLEEP_HISTORY_NIGHTS, STRAIN_HISTORY_DAYS, sleep_need, sleep_score, strain_score)


def _prev_stats(x: list[float | None], t: int) -> tuple[float | None, float | None]:
    """Mean and sample SD over the previous 60 days (today excluded), ≥ 14 values."""
    w = [v for v in x[max(0, t - BASELINE_DAYS):t] if v is not None]
    if len(w) < max(BASELINE_MIN_DAYS, 2):
        return None, None
    return float(np.mean(w)), float(np.std(w, ddof=1))


def _none(v: float) -> float | None:
    return None if v is None or (isinstance(v, float) and math.isnan(v)) else float(v)


def daily_series(rhr: list[float | None], ln_hrv: list[float | None], sleep_min: list[float | None],
                 load: list[float]) -> list[dict]:
    """One dict per consecutive day. Inputs: Apple resting HR, nightly mean ln(SDNN) during sleep,
    asleep minutes of the night ending that morning, and daily load (TRIMP AU; rest days 0).
    Recovery is None (calibrating) until the HRV baseline exists — never scored from RHR/sleep alone.
    """
    n = len(load)
    if not (len(rhr) == len(ln_hrv) == len(sleep_min) == n):
        raise ValueError("all inputs need one value per day")
    ff = fitness_fatigue(load)
    hb = hrv_baseline([np.nan if v is None else v for v in ln_hrv])
    out = []
    for t in range(n):
        rhr_mean, rhr_sd = _prev_stats(rhr, t)
        sleep_mean, sleep_sd = _prev_stats(sleep_min, t)
        hrv_mean, hrv_sd = _none(hb.baseline_mean[t]), _none(hb.baseline_sd[t])
        hrv_nights = sum(v is not None for v in ln_hrv[max(0, t - BASELINE_DAYS):t])
        if hrv_mean is None:
            recovery, components = None, {"hrv": None, "rhr": None, "sleep": None}
        else:
            r = recovery_score(z_score(ln_hrv[t], hrv_mean, hrv_sd) if ln_hrv[t] is not None else None,
                               z_score(rhr[t], rhr_mean, rhr_sd) if rhr[t] is not None else None,
                               z_score(sleep_min[t], sleep_mean, sleep_sd) if sleep_min[t] is not None else None)
            recovery, components = r.score, r.components
        strain = strain_score(load[t], load[max(0, t - STRAIN_HISTORY_DAYS):t])
        need = sleep_need([v for v in sleep_min[max(0, t - SLEEP_HISTORY_NIGHTS):t] if v is not None])
        out.append({
            "fitness": float(ff.fitness[t]), "fatigue": float(ff.fatigue[t]), "form": float(ff.form[t]),
            "hrv_rolling": _none(hb.rolling_mean[t]), "hrv_baseline": hrv_mean, "hrv_baseline_sd": hrv_sd,
            "hrv_lower": _none(hb.lower[t]), "hrv_upper": _none(hb.upper[t]), "hrv_flag": int(hb.flag[t]),
            "rhr_baseline": rhr_mean, "rhr_baseline_sd": rhr_sd,
            "sleep_baseline": sleep_mean, "sleep_baseline_sd": sleep_sd,
            "recovery": recovery, "recovery_components": components,
            "recovery_calibrating": 0 if hrv_mean is not None else max(1, BASELINE_MIN_DAYS - hrv_nights),
            "strain_score": strain["score"], "strain_reference": strain["reference"],
            "strain_calibrating": strain["calibrating_remaining"],
            "sleep_need": need["need_min"], "sleep_score": sleep_score(sleep_min[t], need["need_min"]),
            "sleep_calibrating": need["calibrating_remaining"],
        })
    return out
