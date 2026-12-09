"""Shared heart-rate inputs (ALGORITHMS.md "Shared inputs")."""

from __future__ import annotations

import numpy as np


def hr_max_tanaka(age_years: float) -> float:
    """Age-predicted maximal heart rate.

    Source: Tanaka H, Monahan KD, Seals DR. Age-predicted maximal heart rate revisited.
    J Am Coll Cardiol. 2001;37(1):153-156.  HRmax = 208 − 0.7 × age.
    """
    return 208.0 - 0.7 * age_years


def percent_hrr(hr, hr_rest: float, hr_max: float):
    """Fraction of heart rate reserve (Karvonen), clamped to [0, 1].

    Source: Karvonen MJ, Kentala E, Mustala O. The effects of training on heart rate; a
    longitudinal study. Ann Med Exp Biol Fenn. 1957;35(3):307-315.
    %HRR = (HR − HRrest) / (HRmax − HRrest).  Clamping is our adaptation (sub-resting HR
    and readings above HRmax carry no extra load).
    """
    if hr_max <= hr_rest:
        raise ValueError(f"hr_max ({hr_max}) must exceed hr_rest ({hr_rest})")
    x = (np.asarray(hr, dtype=float) - hr_rest) / (hr_max - hr_rest)
    return np.clip(x, 0.0, 1.0)


def observed_hr_max(hr, min_consecutive: int = 2, tolerance_bpm: float = 3.0) -> float | None:
    """Highest HR sustained across `min_consecutive` consecutive samples.  [OUR DESIGN]

    Optical HR produces single-sample spikes; we take, for every run of `min_consecutive`
    consecutive samples whose spread is ≤ `tolerance_bpm`, the run's minimum, and return the
    largest such value. Returns None if no run qualifies.
    """
    a = np.asarray(hr, dtype=float)
    if a.size < min_consecutive:
        return None
    windows = np.lib.stride_tricks.sliding_window_view(a, min_consecutive)
    ok = (windows.max(axis=1) - windows.min(axis=1)) <= tolerance_bpm
    if not ok.any():
        return None
    return float(windows[ok].min(axis=1).max())
