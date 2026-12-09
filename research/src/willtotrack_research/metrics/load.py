"""Fitness–fatigue (ALGORITHMS.md §2) and session RPE (§5)."""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np

TAU_FITNESS_D = 42.0
TAU_FATIGUE_D = 7.0


@dataclass(frozen=True)
class FitnessFatigue:
    fitness: np.ndarray  # after including day t's load
    fatigue: np.ndarray
    form: np.ndarray  # fitness_{t-1} − fatigue_{t-1}: readiness going *into* day t


def fitness_fatigue(
    daily_load,
    tau_fitness: float = TAU_FITNESS_D,
    tau_fatigue: float = TAU_FATIGUE_D,
    initial_fitness: float = 0.0,
    initial_fatigue: float = 0.0,
) -> FitnessFatigue:
    """Normalized exponentially-weighted fitness/fatigue (CTL/ATL/TSB form).

    Sources: Banister EW, Calvert TW, Savage MV, Bach T. A systems model of training for
    athletic performance. Aust J Sports Med. 1975;7:57-61. Calvert TW, Banister EW, Savage MV,
    Bach T. A systems model of the effects of training on physical performance. IEEE Trans
    Syst Man Cybern. 1976;6(2):94-102. Normalized EWMA form as used in Coggan's Performance
    Management Chart.

    X_t = X_{t−1} + (load_t − X_{t−1}) / τ,  τ = 42 d (fitness), 7 d (fatigue).
    Form_t = Fitness_{t−1} − Fatigue_{t−1}  (Form_0 uses the initial values).
    `daily_load` must be one value per consecutive day; rest days are 0, not missing.
    """
    load = np.asarray(daily_load, dtype=float)
    if np.isnan(load).any():
        raise ValueError("daily_load must not contain NaN (use 0 for rest days)")
    n = load.size
    fit, fat, form = np.empty(n), np.empty(n), np.empty(n)
    f_prev, g_prev = float(initial_fitness), float(initial_fatigue)
    for t in range(n):
        form[t] = f_prev - g_prev
        f_prev += (load[t] - f_prev) / tau_fitness
        g_prev += (load[t] - g_prev) / tau_fatigue
        fit[t], fat[t] = f_prev, g_prev
    return FitnessFatigue(fit, fat, form)


def session_rpe_load(session_rpe: float, duration_min: float) -> float:
    """Session-RPE training load.

    Source: Foster C, Florhaug JA, Franklin J, et al. A new approach to monitoring exercise
    training. J Strength Cond Res. 2001;15(1):109-115.
    Load (AU) = CR-10 session RPE (0–10, asked ~30 min post-session) × duration (min).
    """
    if not 0.0 <= session_rpe <= 10.0:
        raise ValueError("session RPE must be on the CR-10 scale (0–10)")
    if duration_min < 0:
        raise ValueError("duration must be ≥ 0")
    return float(session_rpe * duration_min)
