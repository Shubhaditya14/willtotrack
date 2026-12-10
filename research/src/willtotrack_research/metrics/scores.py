"""Today-dial scores (ALGORITHMS.md §1b strain score, §4b sleep score)  [OUR DESIGN].

Each returns None plus how much more history is needed ("Calibrating — N more nights") instead
of a guessed score.
"""

from __future__ import annotations

import math

from willtotrack_research.metrics.journal import percentile_linear

STRAIN_HISTORY_DAYS = 90
STRAIN_MIN_TRAINING_DAYS = 14
STRAIN_REFERENCE_QUANTILE = 0.95
SLEEP_HISTORY_NIGHTS = 60
SLEEP_MIN_NIGHTS = 14
SLEEP_FLOOR_MIN = 420.0          # ≥ 7 h: AASM/SRS adult consensus (Watson et al. 2015, Sleep 38(6):843–844)
SLEEP_VALID_MIN = 180.0          # nights < 3 h are treated as missing data (watch off), not short sleep
SRPE_MIN_PAIRS = 10


def strain_score(load: float, previous_loads: list[float]) -> dict:
    """0–100 strain from today's load (TRIMP AU) against my own history.

    previous_loads: daily loads of the previous STRAIN_HISTORY_DAYS days (rest days 0; today
    excluded). Reference = 95th percentile of training days (load > 0).
    score = 100 · ln(1 + load) / ln(1 + reference), capped at 100. Log because TRIMP rises
    exponentially with intensity: doubling the load adds a constant number of points.
    """
    training = sorted(v for v in previous_loads if v > 0)
    if len(training) < STRAIN_MIN_TRAINING_DAYS:
        return {"score": None, "reference": None,
                "calibrating_remaining": STRAIN_MIN_TRAINING_DAYS - len(training)}
    reference = percentile_linear(training, STRAIN_REFERENCE_QUANTILE)
    score = min(100.0, 100.0 * math.log1p(max(load, 0.0)) / math.log1p(reference))
    return {"score": score, "reference": reference, "calibrating_remaining": 0}


def sleep_need(previous_asleep_min: list[float]) -> dict:
    """Sleep need (min) = max(7 h, median of my previous 60 valid nights)."""
    nights = sorted(v for v in previous_asleep_min if v >= SLEEP_VALID_MIN)
    if len(nights) < SLEEP_MIN_NIGHTS:
        return {"need_min": None, "calibrating_remaining": SLEEP_MIN_NIGHTS - len(nights)}
    return {"need_min": max(SLEEP_FLOOR_MIN, percentile_linear(nights, 0.5)), "calibrating_remaining": 0}


def sleep_score(asleep_min: float | None, need_min: float | None) -> float | None:
    """% of sleep need (not capped: 110 = 10% more than needed)."""
    if asleep_min is None or need_min is None or need_min <= 0:
        return None
    return 100.0 * asleep_min / need_min


def srpe_trimp_factor(pairs: list[tuple[float, float]]) -> float | None:
    """TRIMP ≈ k · sRPE for strength sessions without usable Watch HR.

    pairs: (srpe_load_au, trimp_au) from my strength sessions that have both (HR coverage ≥ 50%).
    k = Σ(trimp · srpe) / Σ(srpe²) — least squares through the origin (no effort → no load).
    None until SRPE_MIN_PAIRS pairs exist.
    """
    usable = [(s, t) for s, t in pairs if s > 0 and t >= 0]
    if len(usable) < SRPE_MIN_PAIRS:
        return None
    return sum(s * t for s, t in usable) / sum(s * s for s, _ in usable)
