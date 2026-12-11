"""Write golden test vectors (SYNTHETIC inputs only) to research/fixtures/*.json.

The Swift tests in WillToTrackAlgorithmsTests load these files and must reproduce every
`expected` value within `tolerance`. Regenerate with `uv run write-fixtures` after any formula
change, bump ALGO_VERSION, and update the Swift port in the same commit.

Conventions: JSON null = NaN (arrays of doubles) or nil (optional results);
`"expect_error": true` = the function must reject the input (throw / precondition).
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any, Callable

import numpy as np

from willtotrack_research.metrics.cardio import (
    dedupe_overlaps, hr_target_result, hr_zones, pace_target_result, splits, step_windows, time_in_zones,
)
from willtotrack_research.metrics import ALGO_VERSION
from willtotrack_research.metrics.heart_rate import hr_max_tanaka, observed_hr_max, percent_hrr
from willtotrack_research.metrics.hrv import hrv_baseline
from willtotrack_research.metrics.journal import consistency, current_streak, group_difference
from willtotrack_research.metrics.daily import daily_series
from willtotrack_research.metrics.scores import sleep_need, sleep_score, srpe_trimp_factor, strain_score
from willtotrack_research.metrics.set_cost import set_costs
from willtotrack_research.metrics.load import fitness_fatigue, session_rpe_load
from willtotrack_research.metrics.recovery import hrr60, recovery_score, z_score
from willtotrack_research.metrics.strength import e1rm_brzycki, e1rm_epley
from willtotrack_research.metrics.trimp import banister_trimp, edwards_trimp

FIXTURES_DIR = Path(__file__).resolve().parents[2] / "fixtures"
TOLERANCE = {"abs": 1e-9, "rel": 1e-9}


def _clean(x: Any) -> Any:
    """numpy → plain JSON; NaN → None."""
    if isinstance(x, dict):
        return {k: _clean(v) for k, v in x.items()}
    if isinstance(x, (list, tuple, np.ndarray)):
        return [_clean(v) for v in x]
    if isinstance(x, (np.integer,)):
        return int(x)
    if isinstance(x, (float, np.floating)):
        return None if math.isnan(x) else float(x)
    return x


def _case(name: str, fn: Callable, **inputs) -> dict:
    try:
        expected = fn(**inputs)
    except ValueError:
        return {"name": name, "input": _clean(inputs), "expect_error": True}
    return {"name": name, "input": _clean(inputs), "expected": _clean(expected)}


# ---------- deterministic synthetic signals ----------
def synthetic_workout_hr() -> tuple[list[float], list[float]]:
    """35 min session sampled every 5 s: warm-up ramp, 4 × (3 min hard / 2 min easy),
    cool-down, with a 3-minute sensor dropout. Integer bpm like Apple Watch."""
    t = np.arange(0, 35 * 60 + 1, 5.0)
    hr = np.empty_like(t)
    for i, s in enumerate(t):
        m = s / 60
        if m < 5:
            hr[i] = 90 + 10 * m
        elif m < 25:
            hr[i] = 172 if (m - 5) % 5 < 3 else 135
        else:
            hr[i] = 140 - 4 * (m - 25)
        hr[i] += 3 * math.sin(s / 17.0)
    hr = np.round(hr)
    keep = ~((t > 12 * 60) & (t < 15 * 60))  # dropout → one 180 s gap (> 120 s cap)
    return t[keep].tolist(), hr[keep].tolist()


def synthetic_daily_load(days: int = 120) -> list[float]:
    """Mon/Wed/Fri lifting (~60), Sat run (~90), a deload week every 4th week, rest days 0."""
    load = []
    for d in range(days):
        week, dow = divmod(d, 7)
        base = {0: 60.0, 2: 55.0, 4: 65.0, 5: 90.0}.get(dow, 0.0)
        if week % 4 == 3:
            base *= 0.4
        load.append(round(base + (d % 5) * 1.5 if base else 0.0, 2))
    return load


def synthetic_daily_ln_hrv(days: int = 120, seed: int = 7) -> list[float]:
    """ln(SDNN) ≈ 4.5 with a slow wave, noise, a 5-day dip at day 70, and missing nights."""
    rng = np.random.default_rng(seed)
    x = 4.5 + 0.08 * np.sin(np.arange(days) / 9.0) + rng.normal(0, 0.25, days)
    x[70:75] -= 0.45
    x[rng.choice(days, size=days // 6, replace=False)] = np.nan
    return [None if np.isnan(v) else round(float(v), 4) for v in x]


# ---------- per-metric fixture builders ----------
def heart_rate_fixture() -> dict:
    return {
        "hr_max_tanaka": [_case(f"age_{a}", hr_max_tanaka, age_years=a) for a in (18, 22, 40, 65)],
        "percent_hrr": [
            _case("mixed_with_clamping", lambda **k: percent_hrr(**k).tolist(),
                  hr=[40, 60, 90, 120, 179, 180, 200], hr_rest=60, hr_max=180),
            _case("max_not_above_rest", lambda **k: percent_hrr(**k).tolist(),
                  hr=[100], hr_rest=180, hr_max=60),
        ],
        "observed_hr_max": [
            _case("spike_ignored", observed_hr_max, hr=[150, 200, 160, 170, 171]),
            _case("no_stable_pair", observed_hr_max, hr=[150, 200]),
            _case("three_consecutive", observed_hr_max,
                  hr=[180, 181, 179, 190, 150], min_consecutive=3, tolerance_bpm=3.0),
            _case("too_short", observed_hr_max, hr=[170]),
        ],
    }


def trimp_fixture() -> dict:
    t, hr = synthetic_workout_hr()
    as_dict = lambda r: {"trimp": r.trimp, "minutes_counted": r.minutes_counted}
    ban = lambda **k: as_dict(banister_trimp(**k))
    edw = lambda **k: as_dict(edwards_trimp(**k))
    return {
        "banister_trimp": [
            _case("constant_hr_male", ban, times_s=[0, 60, 120], hr=[120, 120, 120],
                  hr_rest=60, hr_max=180, sex="male"),
            _case("constant_hr_female", ban, times_s=[0, 60, 120], hr=[120, 120, 120],
                  hr_rest=60, hr_max=180, sex="female"),
            _case("gap_dropped", ban, times_s=[0, 60, 300], hr=[120, 120, 120],
                  hr_rest=60, hr_max=180, sex="male"),
            _case("single_sample", ban, times_s=[0], hr=[100], hr_rest=60, hr_max=180, sex="male"),
            _case("unsorted_times", ban, times_s=[60, 0], hr=[100, 100],
                  hr_rest=60, hr_max=180, sex="male"),
            _case("bad_sex", ban, times_s=[0, 60], hr=[100, 100],
                  hr_rest=60, hr_max=180, sex="other"),
            _case("synthetic_intervals_male", ban, times_s=t, hr=hr,
                  hr_rest=52, hr_max=190, sex="male"),
            _case("synthetic_intervals_female", ban, times_s=t, hr=hr,
                  hr_rest=52, hr_max=190, sex="female"),
        ],
        "edwards_trimp": [
            _case("zone3_10min", edw, times_s=list(range(0, 601, 60)), hr=[150] * 11, hr_max=200),
            _case("zone_boundary_inclusive", edw, times_s=[0, 60, 120, 180], hr=[100, 120, 140, 160],
                  hr_max=200),
            _case("synthetic_intervals", edw, times_s=t, hr=hr, hr_max=190),
        ],
    }


def load_fixture() -> dict:
    ff = lambda **k: {f: getattr(fitness_fatigue(**k), f).tolist() for f in ("fitness", "fatigue", "form")}
    return {
        "fitness_fatigue": [
            _case("impulse", ff, daily_load=[100.0, 0.0, 0.0]),
            _case("steady_state", ff, daily_load=[50.0] * 5, initial_fitness=50.0, initial_fatigue=50.0),
            _case("nan_rejected", ff, daily_load=[1.0, float("nan")]),
            _case("synthetic_120d", ff, daily_load=synthetic_daily_load()),
            _case("synthetic_120d_custom_tau", ff, daily_load=synthetic_daily_load(),
                  tau_fitness=45.0, tau_fatigue=15.0, initial_fitness=20.0, initial_fatigue=10.0),
        ],
        "session_rpe_load": [
            _case("rpe7_60min", session_rpe_load, session_rpe=7, duration_min=60),
            _case("rpe_out_of_range", session_rpe_load, session_rpe=11, duration_min=60),
            _case("negative_duration", session_rpe_load, session_rpe=5, duration_min=-1),
        ],
    }


def hrv_fixture() -> dict:
    fields = ("rolling_mean", "baseline_mean", "baseline_sd", "lower", "upper", "flag")
    hb = lambda **k: {f: getattr(hrv_baseline(**k), f).tolist() for f in fields}
    x = synthetic_daily_ln_hrv()
    xs = [np.nan if v is None else v for v in x]
    return {
        "hrv_baseline": [
            _case("small_windows", hb, daily_ln_hrv=[1.0, 2.0, 3.0, np.nan, 5.0], rolling_days=3,
                  rolling_min_days=2, baseline_days=3, baseline_min_days=2),
            _case("synthetic_120d_defaults", hb, daily_ln_hrv=xs),
            _case("synthetic_120d_30d_baseline", hb, daily_ln_hrv=xs, baseline_days=30,
                  baseline_min_days=10),
        ]
    }


def recovery_fixture() -> dict:
    rs = lambda **k: (lambda r: {"score": r.score, "components": r.components})(recovery_score(**k))
    return {
        "z_score": [
            _case("plain", z_score, value=12.0, baseline_mean=10.0, baseline_sd=1.0),
            _case("clamped_high", z_score, value=20.0, baseline_mean=10.0, baseline_sd=1.0),
            _case("clamped_low", z_score, value=0.0, baseline_mean=10.0, baseline_sd=2.0),
            _case("zero_sd", z_score, value=10.0, baseline_mean=10.0, baseline_sd=0.0),
            _case("nan_value", z_score, value=float("nan"), baseline_mean=10.0, baseline_sd=1.0),
        ],
        "recovery_score": [
            _case("all_zero", rs, hrv_z=0.0, rhr_z=0.0, sleep_z=0.0),
            _case("sleep_capped", rs, hrv_z=1.0, rhr_z=-1.0, sleep_z=2.0),
            _case("poor_day", rs, hrv_z=-1.5, rhr_z=2.0, sleep_z=-1.0),
            _case("hrv_only", rs, hrv_z=1.0, rhr_z=None, sleep_z=None),
            _case("all_missing", rs, hrv_z=None, rhr_z=None, sleep_z=None),
            _case("custom_weights", rs, hrv_z=1.0, rhr_z=1.0, sleep_z=-0.5,
                  weights={"hrv": 2.0, "rhr": 1.0, "sleep": 0.5}),
        ],
        "hrr60": [
            _case("interpolated", hrr60, times_s=[0, 55, 65], hr=[170, 150, 130]),
            _case("exact_sample", hrr60, times_s=[0, 60], hr=[170, 140]),
            _case("bracket_gap_too_large", hrr60, times_s=[0, 30, 90], hr=[170, 150, 130]),
            _case("window_too_short", hrr60, times_s=[0, 55, 65], hr=[170, 150, 130], window_end_s=58),
            _case("peak_inside_window", hrr60, times_s=[0, 10, 20, 75, 80, 85],
                  hr=[180, 150, 160, 120, 118, 119], window_start_s=5, window_end_s=100),
            _case("empty", hrr60, times_s=[], hr=[]),
        ],
    }


def strength_fixture() -> dict:
    cases = {"e1rm_epley": [], "e1rm_brzycki": []}
    for fn_name, fn in (("e1rm_epley", e1rm_epley), ("e1rm_brzycki", e1rm_brzycki)):
        for w, r in ((100, 1), (100, 5), (100, 10), (100, 11), (82.5, 8), (100, 0), (-5, 3)):
            cases[fn_name].append(_case(f"w{w}_r{r}", fn, weight=w, reps=r))
    return cases


def synthetic_journal(days: int, effect: float, seed: int) -> tuple[list[bool], list[float]]:
    """Weekly-ish yes/no pattern and an autocorrelated outcome with a known yes-effect."""
    rng = np.random.default_rng(seed)
    is_yes = [bool((d % 7) in (1, 3, 5) or rng.random() < 0.15) for d in range(days)]
    noise = np.cumsum(rng.normal(0, 0.8, days)) * 0.3 + rng.normal(0, 2.0, days)
    values = [round(60 + float(n) + (effect if y else 0.0), 3) for y, n in zip(is_yes, noise)]
    return is_yes, values


def journal_fixture() -> dict:
    cases: dict[str, list] = {"group_difference": [], "current_streak": [], "consistency": []}
    for name, (days, effect, seed) in {"effect_minus4_90d": (90, -4.0, 3), "no_effect_60d": (60, 0.0, 5),
                                       "effect_plus2_200d": (200, 2.0, 11)}.items():
        is_yes, values = synthetic_journal(days, effect, seed)
        cases["group_difference"].append(_case(name, group_difference, is_yes=is_yes, values=values,
                                               block_length=7, resamples=500, seed=42))
    few = [True] * 9 + [False] * 30
    cases["group_difference"].append(_case("too_few_yes", group_difference, is_yes=few,
                                           values=[1.0] * 39, block_length=7, resamples=50, seed=1))
    cases["group_difference"].append(_case("short_series_block_shrinks", group_difference,
                                           is_yes=[True, False] * 10, values=[float(i) for i in range(20)],
                                           block_length=30, resamples=200, seed=9))
    for name, days, today in (("today_logged", [10, 11, 12], 12), ("today_not_yet", [9, 10, 11], 12),
                              ("broken", [8, 10, 11, 12], 12), ("none", [], 12), ("gap_yesterday", [10], 12)):
        cases["current_streak"].append(_case(name, current_streak, days=days, today=today))
    for name, days, first, today in (("half", [0, 2, 4, 6], 0, 7), ("all", [5, 6, 7], 5, 7),
                                     ("duplicates_and_outside", [1, 1, 3, 20], 0, 9), ("future_start", [], 10, 9)):
        cases["consistency"].append(_case(name, consistency, days=days, first_day=first, today=today))
    return cases


def synthetic_set_session() -> tuple[list[dict], list[float], list[float]]:
    """5 s HR samples over 15 min: baseline ~95 bpm, sets push HR up, then exponential recovery.

    Sets (start, end, key, peak rise): three identical squat sets (the third harder → drift),
    a set without a start time, a set during a sensor dropout, a set with an optical spike,
    and a set starting at t=5 s (no baseline yet).
    """
    sets = [(5, 35, "row|60|10", 30), (150, 190, "squat|100|5", 40), (330, 370, "squat|100|5", 42),
            (480, 520, "squat|100|5", 52), (None, 560, "curl|15|12", 20), (620, 660, "press|50|8", 35),
            (760, 800, "lunge|40|10", 38)]
    times = np.arange(0.0, 905.0, 5.0)
    hr = []
    for t in times:
        value = 95.0 + 1.5 * math.sin(t / 37.0)
        for start, end, _, rise in sets:
            begin = start if start is not None else end - 40
            if begin <= t <= end:
                value += rise * (t - begin) / (end - begin)
            elif t > end:
                value += rise * math.exp(-(t - end) / 40.0)
        hr.append(round(value, 2))
    keep = [not (630 <= t <= 655) for t in times]                 # dropout inside the press set
    times = [float(t) for t, k in zip(times, keep) if k]
    hr = [h for h, k in zip(hr, keep) if k]
    spike = times.index(775.0)
    hr[spike] += 40.0                                             # optical spike in the lunge set
    return [{"start_s": a, "end_s": float(b), "key": k} for a, b, k, _ in sets], times, hr


def set_cost_fixture() -> dict:
    sets, times, hr = synthetic_set_session()
    return {"set_costs": [
        _case("session_with_quality_cases", set_costs, sets=sets, times_s=times, hr=hr, hr_rest=55.0, hr_max=190.0),
        _case("empty_session", set_costs, sets=[], times_s=times[:3], hr=hr[:3], hr_rest=55.0, hr_max=190.0),
    ]}


def scores_fixture() -> dict:
    rng = np.random.default_rng(21)
    history = [0.0 if d % 3 == 2 else round(float(rng.gamma(4.0, 20.0)), 3) for d in range(90)]
    nights = [round(float(v), 1) for v in rng.normal(445, 35, 60)] + [95.0, 120.0]   # two watch-off nights
    pairs = [(round(float(s), 2), round(float(0.12 * s + rng.normal(0, 6)), 2)) for s in rng.uniform(200, 600, 12)]
    return {
        "strain_score": [
            _case("typical_day", strain_score, load=80.0, previous_loads=history),
            _case("rest_day", strain_score, load=0.0, previous_loads=history),
            _case("above_reference_capped", strain_score, load=5000.0, previous_loads=history),
            _case("calibrating", strain_score, load=50.0, previous_loads=[60.0] * 10 + [0.0] * 30),
        ],
        "sleep_need": [
            _case("own_median_above_floor", sleep_need, previous_asleep_min=nights),
            _case("short_sleeper_gets_floor", sleep_need, previous_asleep_min=[360.0 + i for i in range(30)]),
            _case("calibrating", sleep_need, previous_asleep_min=[430.0] * 9 + [100.0] * 20),
        ],
        "sleep_score": [
            _case("on_need", sleep_score, asleep_min=450.0, need_min=450.0),
            _case("short", sleep_score, asleep_min=360.0, need_min=450.0),
            _case("no_need_yet", sleep_score, asleep_min=360.0, need_min=None),
        ],
        "srpe_trimp_factor": [
            _case("twelve_pairs", srpe_trimp_factor, pairs=pairs),
            _case("too_few", srpe_trimp_factor, pairs=pairs[:9]),
        ],
    }


def daily_fixture() -> dict:
    """150 synthetic days with gaps: Watch off some nights, no RHR on a few days, rest days."""
    rng = np.random.default_rng(31)
    days = 150
    load = [0.0 if d % 7 in (2, 5) else round(float(rng.gamma(3.0, 25.0)), 3) for d in range(days)]
    rhr = [None if d % 23 == 4 else round(float(52 + rng.normal(0, 2)), 2) for d in range(days)]
    ln_hrv = [None if d % 11 == 3 else round(float(math.log(60) + rng.normal(0, 0.12)), 4) for d in range(days)]
    sleep = [None if d % 13 == 6 else round(float(rng.normal(440, 40)), 1) for d in range(days)]
    return {"daily_series": [_case("synthetic_150d", daily_series, rhr=rhr, ln_hrv=ln_hrv, sleep_min=sleep, load=load),
                             _case("first_week_all_calibrating", daily_series, rhr=rhr[:7], ln_hrv=ln_hrv[:7],
                                   sleep_min=sleep[:7], load=load[:7])]}


def cardio_fixture() -> dict:
    """Synthetic 4×4-style run: 5 s HR, 2 s distance samples, one 45 s pause."""
    t, hr = synthetic_workout_hr()
    lower = hr_zones(52.0, 190.0)
    rng = np.random.default_rng(41)
    dist, s = [], 0.0
    while s < 35 * 60:
        if abs(s - 600) < 1e-9:
            s += 45.0                       # paused 600–645 s: no distance
        dist.append([s, s + 2.0, round(float(2 * (3.2 + 0.4 * rng.standard_normal())), 3)])
        s += 2.0
    pauses = [[600.0, 645.0]]
    goals = [{"kind": "time", "value": 300}] + [{"kind": "time", "value": 180}, {"kind": "time", "value": 120}] * 4 \
        + [{"kind": "distance", "value": 800}, {"kind": "open"}]
    windows = step_windows(goals, duration_s=35 * 60, pauses=pauses, distance_samples=dist)
    return {
        "hr_zones": [
            _case("default_bounds", hr_zones, hr_rest=52.0, hr_max=190.0),
            _case("custom_bounds", hr_zones, hr_rest=60.0, hr_max=185.0, bounds=[0.55, 0.65, 0.72, 0.84, 0.93]),
            _case("max_below_rest", hr_zones, hr_rest=190.0, hr_max=60.0),
        ],
        "time_in_zones": [
            _case("synthetic_intervals", time_in_zones, times_s=t, hr=hr, lower_bpm=lower),
            _case("single_sample", time_in_zones, times_s=[0.0], hr=[150.0], lower_bpm=lower),
        ],
        "splits": [
            _case("synthetic_run", splits, distance_samples=dist, pauses=pauses),
            _case("half_km_splits", splits, distance_samples=dist[:400], pauses=pauses, split_m=500.0),
            _case("no_distance", splits, distance_samples=[], pauses=[]),
        ],
        "step_windows": [
            _case("warmup_4x_distance_open", step_windows, goals=goals, duration_s=35 * 60.0,
                  pauses=pauses, distance_samples=dist),
            _case("ended_early", step_windows, goals=goals, duration_s=900.0, pauses=pauses, distance_samples=dist),
            _case("open_in_middle", step_windows, goals=[{"kind": "time", "value": 60}, {"kind": "open"},
                                                         {"kind": "time", "value": 60}], duration_s=600.0),
        ],
        "hr_target_result": [
            _case(f"interval_{i}", hr_target_result, times_s=t, hr=hr, start_s=w[0], end_s=w[1],
                  low=lower[3], high=190.0)
            for i, w in enumerate(windows[1:9]) if w is not None
        ] + [
            _case("dropout_window", hr_target_result, times_s=t, hr=hr, start_s=700.0, end_s=900.0, low=150.0, high=180.0),
            _case("bad_range", hr_target_result, times_s=t, hr=hr, start_s=0.0, end_s=60.0, low=170.0, high=160.0),
        ],
        "pace_target_result": [
            _case("distance_step", pace_target_result, distance_samples=dist, pauses=pauses,
                  start_s=windows[9][0], end_s=windows[9][1], fast_s_per_km=280.0, slow_s_per_km=330.0),
            _case("across_pause", pace_target_result, distance_samples=dist, pauses=pauses,
                  start_s=500.0, end_s=800.0, fast_s_per_km=280.0, slow_s_per_km=300.0),
            _case("too_short", pace_target_result, distance_samples=dist, pauses=pauses,
                  start_s=0.0, end_s=4.0, fast_s_per_km=280.0, slow_s_per_km=330.0),
        ],
        "dedupe_overlaps": [
            _case("mixed", dedupe_overlaps, workouts=[
                {"start_s": 0.0, "end_s": 3600.0, "coverage": 0.95},
                {"start_s": 60.0, "end_s": 3500.0, "coverage": 0.95},
                {"start_s": 3000.0, "end_s": 7200.0, "coverage": 0.9},
                {"start_s": 3300.0, "end_s": 3400.0, "coverage": 0.2},
                {"start_s": -3600.0, "end_s": 12600.0, "coverage": 0.1}]),
            _case("ties_keep_first", dedupe_overlaps, workouts=[
                {"start_s": 0.0, "end_s": 600.0, "coverage": 0.5}, {"start_s": 0.0, "end_s": 600.0, "coverage": 0.5}]),
        ],
    }


BUILDERS: dict[str, tuple[Callable[[], dict], str]] = {
    "heart_rate": (heart_rate_fixture, "Shared inputs (Tanaka 2001, Karvonen 1957, observed HRmax [OUR DESIGN])"),
    "trimp": (trimp_fixture, "§1 Banister 1991 / Edwards 1993 TRIMP"),
    "load": (load_fixture, "§2 fitness–fatigue (normalized EWMA), §5 session RPE (Foster 2001)"),
    "hrv_baseline": (hrv_fixture, "§3 ln-HRV baseline with SWC (Plews 2012/2013, Buchheit 2014)"),
    "recovery": (recovery_fixture, "§4 draft recovery [OUR DESIGN], §6 HRR60 (Cole 1999)"),
    "strength": (strength_fixture, "§9 e1RM (Epley 1985, Brzycki 1993)"),
    "journal": (journal_fixture, "§10 journal insights: moving block bootstrap (Künsch 1989), streaks"),
    "set_cost": (set_cost_fixture, "§6 per-set cost [OUR DESIGN]: %HRR (Karvonen 1957), HRR60 (Cole 1999)"),
    "scores": (scores_fixture, "§1b strain score, §4b sleep score [OUR DESIGN]; sleep floor Watson 2015"),
    "cardio": (cardio_fixture, "§11 cardio: Karvonen zones, time in zone, splits, interval targets, overlaps [OUR DESIGN]"),
    "daily": (daily_fixture, "daily_metrics series: §2 load, §3 HRV band, §4 recovery draft, §1b/§4b scores"),
}


def build_all() -> dict[str, dict]:
    out = {}
    for name, (builder, spec) in BUILDERS.items():
        out[name] = {
            "fixture": name, "algo_version": ALGO_VERSION, "spec": f"docs/ALGORITHMS.md {spec}",
            "synthetic": True, "tolerance": TOLERANCE, "functions": builder(),
        }
    return out


def render(doc: dict) -> str:
    return json.dumps(doc, indent=1, ensure_ascii=False, allow_nan=False) + "\n"


def main() -> None:
    FIXTURES_DIR.mkdir(exist_ok=True)
    for name, doc in build_all().items():
        path = FIXTURES_DIR / f"{name}.json"
        path.write_text(render(doc))
        n = sum(len(c) for c in doc["functions"].values())
        print(f"wrote {path.relative_to(FIXTURES_DIR.parent)}  ({n} cases)")


if __name__ == "__main__":
    main()
