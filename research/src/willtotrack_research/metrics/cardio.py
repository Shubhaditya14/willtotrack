"""Structured cardio: HR zones, time in zone, splits, interval targets, overlap rule (ALGORITHMS.md §11)."""

from __future__ import annotations

import numpy as np

from willtotrack_research.metrics.trimp import DEFAULT_MAX_GAP_S, _intervals

# Lower edge of zones 1..5 as a fraction of HRR. [OUR DESIGN — boundary choice] Edwards' (1993)
# decile edges, applied to Karvonen %HRR instead of %HRmax. Overridable in the app.
DEFAULT_ZONE_BOUNDS = (0.5, 0.6, 0.7, 0.8, 0.9)

# Interval target rules [OUR DESIGN].
TARGET_LAG_MAX_S = 90.0        # HR needs time to reach a new level: skip min(90 s, ⅓ of the step)
TARGET_LAG_FRACTION = 1 / 3
TARGET_HIT_FRACTION = 0.5      # hit = ≥ 50% of the scored time inside the target
TARGET_MIN_COVERAGE = 0.5      # < 50% HR coverage of the scored window → no verdict
PACE_MIN_DISTANCE_M = 50.0

# Overlap rule [OUR DESIGN]: a workout ≥ 50% inside higher-priority workouts is a duplicate.
OVERLAP_DUPLICATE_FRACTION = 0.5


def hr_zones(hr_rest: float, hr_max: float, bounds=DEFAULT_ZONE_BOUNDS) -> list[float]:
    """Lower bpm edge of zones 1..5: HRrest + f · (HRmax − HRrest) (Karvonen et al. 1957)."""
    if hr_max <= hr_rest:
        raise ValueError("hr_max must exceed hr_rest")
    b = np.asarray(bounds, dtype=float)
    if b.size != 5 or np.any(np.diff(b) <= 0) or b[0] < 0 or b[-1] > 1:
        raise ValueError("bounds must be 5 strictly ascending fractions in [0, 1]")
    return [float(hr_rest + f * (hr_max - hr_rest)) for f in b]


def time_in_zones(times_s, hr, lower_bpm, max_gap_s: float = DEFAULT_MAX_GAP_S) -> list[float]:
    """Seconds in [below zone 1, zone 1, …, zone 5]. Same intervals as TRIMP (§1): interval HR =
    mean of its endpoints, gaps > max_gap_s dropped. Zones are lower-inclusive."""
    lower = np.asarray(lower_bpm, dtype=float)
    if lower.size != 5 or np.any(np.diff(lower) <= 0):
        raise ValueError("lower_bpm must be 5 strictly ascending values")
    minutes, h = _intervals(times_s, hr, max_gap_s)
    zone = np.searchsorted(lower, h, side="right")  # 0..5
    return [float(np.sum(minutes[zone == z]) * 60.0) for z in range(6)]


# ---------- time and distance helpers (seconds from workout start) ----------
def _paused_before(t: float, pauses) -> float:
    return float(sum(max(0.0, min(e, t) - s) for s, e in pauses))


def _active_to_elapsed(active: float, pauses) -> float:
    """Elapsed time at which `active` seconds of non-paused time have passed."""
    t = active
    for s, e in sorted(pauses):
        if s <= t:
            t += e - s
        else:
            break
    return float(t)


def _distance_knots(distance_samples):
    """(time, cumulative metres) knots; distance spread evenly within each sample."""
    times, cum, total = [0.0], [0.0], 0.0
    for s, e, m in sorted(distance_samples):
        if s > times[-1]:
            times.append(float(s)); cum.append(total)
        total += float(m)
        times.append(float(max(e, s, times[-1]))); cum.append(total)   # overlapping samples: clamp
    return np.asarray(times), np.asarray(cum)


def _distance_at(t: float, knots) -> float:
    times, cum = knots
    return float(np.interp(t, times, cum))


def _time_at_distance(d: float, knots) -> float | None:
    times, cum = knots
    if d > cum[-1]:
        return None
    k = int(np.searchsorted(cum, d, side="left"))
    if k == 0:
        return float(times[0])
    t0, t1, c0, c1 = times[k - 1], times[k], cum[k - 1], cum[k]
    return float(t1 if c1 == c0 else t0 + (d - c0) / (c1 - c0) * (t1 - t0))


def splits(distance_samples, pauses=(), split_m: float = 1000.0) -> list[dict]:
    """Per-split elapsed time minus pauses. distance_samples: (start_s, end_s, metres) of Apple's
    cumulative distance samples; a final partial split is included when > 0 m."""
    knots = _distance_knots(distance_samples)
    total = float(knots[1][-1])
    out, prev_t, prev_d, k = [], 0.0, 0.0, 1
    while k * split_m <= total + 1e-9:
        t = _time_at_distance(k * split_m, knots)
        out.append({"index": k, "distance_m": split_m,
                    "seconds": (t - _paused_before(t, pauses)) - (prev_t - _paused_before(prev_t, pauses))})
        prev_t, prev_d, k = t, k * split_m, k + 1
    if total - prev_d > 1e-9:
        t = float(knots[0][-1])
        out.append({"index": k, "distance_m": total - prev_d,
                    "seconds": (t - _paused_before(t, pauses)) - (prev_t - _paused_before(prev_t, pauses))})
    return out


def step_windows(goals, duration_s: float, pauses=(), distance_samples=()) -> list[list[float] | None]:
    """Rebuild each planned step's [start, end] from its goal [OUR DESIGN].

    goals: {"kind": "time", "value": s} (active seconds) / {"kind": "distance", "value": m} /
    {"kind": "open"}. An open step is only placeable when it is the last one (ends with the
    workout); after an unplaceable step, or once the workout has ended, steps are None.
    """
    knots = _distance_knots(distance_samples)
    out: list[list[float] | None] = []
    t, lost = 0.0, False
    for i, g in enumerate(goals):
        if lost or t >= duration_s:
            out.append(None)
            continue
        kind = g["kind"]
        if kind == "time":
            end = _active_to_elapsed(t - _paused_before(t, pauses) + float(g["value"]), pauses)
        elif kind == "distance":
            end = _time_at_distance(_distance_at(t, knots) + float(g["value"]), knots)
            if end is None:
                end = duration_s
        elif kind == "open" and i == len(goals) - 1:
            end = duration_s
        else:
            out.append(None)
            lost = True
            continue
        end = min(end, duration_s)
        out.append([t, end])
        t = end
    return out


def hr_target_result(times_s, hr, start_s: float, end_s: float, low: float, high: float,
                     max_gap_s: float = DEFAULT_MAX_GAP_S) -> dict:
    """Time in [low, high] bpm over a step, after skipping the HR lag [OUR DESIGN].

    Scored window = [start + min(90 s, ⅓ step), end]; an HR interval counts toward the window
    its midpoint falls in. hit = in-range ≥ 50% of the scored HR time; None if HR covers < 50%.
    """
    if high < low:
        raise ValueError("high must be ≥ low")
    lag = min(TARGET_LAG_MAX_S, TARGET_LAG_FRACTION * (end_s - start_s))
    w0 = start_s + lag
    t = np.asarray(times_s, dtype=float)
    h = np.asarray(hr, dtype=float)
    out = {"scored_s": 0.0, "in_fraction": None, "below_fraction": None, "above_fraction": None,
           "mean_hr": None, "hit": None}
    if t.size < 2 or end_s <= w0:
        return out
    dt = np.diff(t)
    mid = (t[:-1] + t[1:]) / 2
    hm = (h[:-1] + h[1:]) / 2
    keep = (dt > 0) & (dt <= max_gap_s) & (mid >= w0) & (mid < end_s)
    secs, hk = dt[keep], hm[keep]
    scored = float(np.sum(secs))
    out["scored_s"] = scored
    if scored <= 0:
        return out
    out["in_fraction"] = float(np.sum(secs[(hk >= low) & (hk <= high)]) / scored)
    out["below_fraction"] = float(np.sum(secs[hk < low]) / scored)
    out["above_fraction"] = float(np.sum(secs[hk > high]) / scored)
    out["mean_hr"] = float(np.sum(secs * hk) / scored)
    if scored >= TARGET_MIN_COVERAGE * (end_s - w0):
        out["hit"] = bool(out["in_fraction"] >= TARGET_HIT_FRACTION)
    return out


def pace_target_result(distance_samples, pauses, start_s: float, end_s: float,
                       fast_s_per_km: float, slow_s_per_km: float) -> dict:
    """Mean pace over a step (active seconds per km) vs a pace range; hit = inside the range."""
    if slow_s_per_km < fast_s_per_km:
        raise ValueError("slow pace must be ≥ fast pace (seconds per km)")
    knots = _distance_knots(distance_samples)
    dist = _distance_at(end_s, knots) - _distance_at(start_s, knots)
    active = (end_s - _paused_before(end_s, pauses)) - (start_s - _paused_before(start_s, pauses))
    if dist < PACE_MIN_DISTANCE_M or active <= 0:
        return {"distance_m": dist, "pace_s_per_km": None, "hit": None}
    pace = active / (dist / 1000.0)
    return {"distance_m": dist, "pace_s_per_km": pace, "hit": bool(fast_s_per_km <= pace <= slow_s_per_km)}


def dedupe_overlaps(workouts) -> list[dict]:
    """Count overlapping workouts once [OUR DESIGN].

    workouts: {"start_s", "end_s", "coverage"} (coverage = HR minutes ÷ duration). Priority: higher
    coverage, then longer, then earlier, then input order. A workout with ≥ 50% of its duration
    inside higher-priority kept workouts is a duplicate; otherwise it is kept and the overlapping
    windows are excluded from its HR (so shared minutes count once).
    """
    order = sorted(range(len(workouts)), key=lambda i: (-workouts[i]["coverage"],
                                                        -(workouts[i]["end_s"] - workouts[i]["start_s"]),
                                                        workouts[i]["start_s"], i))
    kept: list[int] = []
    out: list[dict] = [{} for _ in workouts]
    for i in order:
        s, e = workouts[i]["start_s"], workouts[i]["end_s"]
        windows = []
        for k in kept:
            a, b = max(s, workouts[k]["start_s"]), min(e, workouts[k]["end_s"])
            if b > a:
                windows.append([a, b])
        windows.sort()
        merged: list[list[float]] = []
        for a, b in windows:
            if merged and a <= merged[-1][1]:
                merged[-1][1] = max(merged[-1][1], b)
            else:
                merged.append([a, b])
        overlap = sum(b - a for a, b in merged)
        duplicate = (e - s) > 0 and overlap >= OVERLAP_DUPLICATE_FRACTION * (e - s)
        out[i] = {"duplicate": duplicate, "exclude": merged}
        if not duplicate:
            kept.append(i)
    return out
