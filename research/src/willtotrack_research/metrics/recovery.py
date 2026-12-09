"""Draft recovery score (ALGORITHMS.md §4) and HR recovery (§6 / Cole 1999)."""

from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np

Z_CLAMP = 3.0


def z_score(value: float, baseline_mean: float, baseline_sd: float) -> float | None:
    """(value − mean) / sd, clamped to ±3; None if any input is missing or sd ≤ 0."""
    if any(v is None or math.isnan(v) for v in (value, baseline_mean, baseline_sd)):
        return None
    if baseline_sd <= 0:
        return None
    return max(-Z_CLAMP, min(Z_CLAMP, (value - baseline_mean) / baseline_sd))


@dataclass(frozen=True)
class RecoveryResult:
    score: float | None  # 0–100
    components: dict[str, float | None]  # signed so that higher = better recovered


def recovery_score(
    hrv_z: float | None, rhr_z: float | None, sleep_z: float | None, weights=None
) -> RecoveryResult:
    """[OUR DESIGN — draft] Weighted mean of component z-scores mapped to 0–100 via Φ.

    Components (higher = better): +HRV z (ln HRV vs baseline, Plews/Buchheit §3),
    −RHR z (RHR vs baseline; elevated RHR = worse), +sleep z capped at 0 (short sleep
    penalises, extra sleep does not add credit). Missing components are dropped and the
    remaining weights renormalised; None if all are missing.
    score = 100 · Φ(Σ wᵢ·zᵢ / Σ wᵢ), Φ = standard normal CDF. Equal weights by default.
    """
    comps = {
        "hrv": hrv_z,
        "rhr": None if rhr_z is None else -rhr_z,
        "sleep": None if sleep_z is None else min(0.0, sleep_z),
    }
    weights = weights or {"hrv": 1.0, "rhr": 1.0, "sleep": 1.0}
    num = den = 0.0
    for k, z in comps.items():
        if z is not None:
            num += weights[k] * z
            den += weights[k]
    if den == 0:
        return RecoveryResult(None, comps)
    zbar = num / den
    return RecoveryResult(100.0 * 0.5 * (1.0 + math.erf(zbar / math.sqrt(2.0))), comps)


def hrr60(
    times_s, hr, window_start_s: float | None = None, window_end_s: float | None = None,
    max_bracket_gap_s: float = 15.0,
) -> float | None:
    """Heart-rate recovery: peak HR minus HR 60 s after the peak.

    Source: Cole CR, Blackstone EH, Pashkow FJ, Snader CE, Lauer MS. Heart-rate recovery
    immediately after exercise as a predictor of mortality. N Engl J Med. 1999;341(18):1351-1357.
    (Defined there as the drop from peak exercise HR to HR 1 min after stopping a graded test;
    ≤12 bpm abnormal.)

    Our adaptation: peak = max sample within [window_start, window_end]; HR at peak+60 s is
    linearly interpolated between the two samples bracketing it, which must lie within the
    window and be ≤ `max_bracket_gap_s` apart. Returns None otherwise.
    """
    t = np.asarray(times_s, dtype=float)
    h = np.asarray(hr, dtype=float)
    lo = -np.inf if window_start_s is None else window_start_s
    hi = np.inf if window_end_s is None else window_end_s
    inside = (t >= lo) & (t <= hi)
    if not inside.any():
        return None
    ti, hi_vals = t[inside], h[inside]
    k = int(np.argmax(hi_vals))
    target = ti[k] + 60.0
    j = int(np.searchsorted(ti, target, side="left"))
    if j >= ti.size:
        return None
    if ti[j] == target:
        return float(hi_vals[k] - hi_vals[j])
    if j == 0 or ti[j] - ti[j - 1] > max_bracket_gap_s:
        return None
    frac = (target - ti[j - 1]) / (ti[j] - ti[j - 1])
    hr_at = hi_vals[j - 1] + frac * (hi_vals[j] - hi_vals[j - 1])
    return float(hi_vals[k] - hr_at)
