"""Estimated one-repetition maximum (ALGORITHMS.md §9)."""

from __future__ import annotations

MAX_REPS = 10


def _check(weight: float, reps: int) -> None:
    if weight < 0:
        raise ValueError("weight must be ≥ 0")
    if reps < 1:
        raise ValueError("reps must be ≥ 1")


def e1rm_epley(weight: float, reps: int) -> float | None:
    """Epley B. Poundage Chart. Boyd Epley Workout. Lincoln, NE: Body Enterprises; 1985.

    1RM = w · (1 + reps/30). reps = 1 → w (formula would give 1.033w). None if reps > 10.
    """
    _check(weight, reps)
    if reps > MAX_REPS:
        return None
    return float(weight) if reps == 1 else weight * (1.0 + reps / 30.0)


def e1rm_brzycki(weight: float, reps: int) -> float | None:
    """Brzycki M. Strength testing—predicting a one-rep max from reps-to-fatigue.
    J Phys Educ Recreat Dance. 1993;64(1):88-90.

    1RM = w · 36 / (37 − reps). Exact at reps = 1. None if reps > 10.
    """
    _check(weight, reps)
    if reps > MAX_REPS:
        return None
    return weight * 36.0 / (37.0 - reps)
