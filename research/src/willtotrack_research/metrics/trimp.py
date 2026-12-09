"""Training impulse (ALGORITHMS.md §1)."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from willtotrack_research.metrics.heart_rate import percent_hrr

# Banister weighting constants: y = a · e^(b · %HRR)
BANISTER_CONSTANTS = {"male": (0.64, 1.92), "female": (0.86, 1.67)}
EDWARDS_ZONE_LOWER = np.array([0.5, 0.6, 0.7, 0.8, 0.9])  # fraction of HRmax, weights 1..5
DEFAULT_MAX_GAP_S = 120.0


@dataclass(frozen=True)
class TrimpResult:
    trimp: float
    minutes_counted: float  # minutes of valid (gap-capped) HR coverage


def _intervals(times_s, hr, max_gap_s: float):
    """Consecutive-sample intervals: (minutes, interval HR = mean of endpoints), gaps dropped."""
    t = np.asarray(times_s, dtype=float)
    h = np.asarray(hr, dtype=float)
    if t.shape != h.shape:
        raise ValueError("times_s and hr must have the same length")
    if t.size < 2:
        return np.empty(0), np.empty(0)
    if np.any(np.diff(t) < 0):
        raise ValueError("times_s must be sorted ascending")
    dt = np.diff(t)
    keep = (dt > 0) & (dt <= max_gap_s)
    return dt[keep] / 60.0, ((h[:-1] + h[1:]) / 2.0)[keep]


def banister_trimp(
    times_s, hr, hr_rest: float, hr_max: float, sex: str, max_gap_s: float = DEFAULT_MAX_GAP_S
) -> TrimpResult:
    """Banister exponential TRIMP integrated over HR sample intervals.

    Source: Banister EW. Modeling elite athletic performance. In: MacDougall JD, Wenger HA,
    Green HJ, eds. Physiological Testing of Elite Athletes. Human Kinetics; 1991:403-424.
    TRIMP = Σ Δt(min) · x · a · e^(b·x), x = %HRR; (a, b) = (0.64, 1.92) male, (0.86, 1.67) female.

    Our adaptation: the original uses session-mean HR × duration. We integrate per interval
    between consecutive samples, using the mean of the two endpoint HRs; intervals longer
    than `max_gap_s` are treated as missing data (not interpolated).
    """
    if sex not in BANISTER_CONSTANTS:
        raise ValueError(f"sex must be one of {sorted(BANISTER_CONSTANTS)}")
    a, b = BANISTER_CONSTANTS[sex]
    minutes, h = _intervals(times_s, hr, max_gap_s)
    x = percent_hrr(h, hr_rest, hr_max)
    return TrimpResult(
        trimp=float(np.sum(minutes * x * a * np.exp(b * x))),
        minutes_counted=float(np.sum(minutes)),
    )


def edwards_trimp(
    times_s, hr, hr_max: float, max_gap_s: float = DEFAULT_MAX_GAP_S
) -> TrimpResult:
    """Edwards summated-heart-rate-zone TRIMP.

    Source: Edwards S. The Heart Rate Monitor Book. Polar Electro Oy; 1993.
    Minutes in 50–60 / 60–70 / 70–80 / 80–90 / 90–100 % HRmax × weights 1 / 2 / 3 / 4 / 5.
    Zones are lower-inclusive; ≥100% counts as zone 5; <50% scores 0.
    Same interval integration and gap rule as `banister_trimp`.
    """
    minutes, h = _intervals(times_s, hr, max_gap_s)
    weight = np.searchsorted(EDWARDS_ZONE_LOWER, h / hr_max, side="right")  # 0..5
    return TrimpResult(
        trimp=float(np.sum(minutes * weight)), minutes_counted=float(np.sum(minutes))
    )
