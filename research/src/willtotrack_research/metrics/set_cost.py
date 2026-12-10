"""Per-set physiological cost (ALGORITHMS.md §6)  [OUR DESIGN].

Built from %HRR (Karvonen 1957), TRIMP-style interval integration (§1) and heart-rate recovery
(Cole 1999). Every set either gets its numbers or a quality reason — never a guessed value.

Set window = set start → min(next set's start (or end, if it has no start), set end + 120 s).
- rise = peak HR in the window − mean HR in the 30 s before the set (baseline)
- cost = Σ over sample intervals in the window of max(0, interval %HRR − baseline %HRR) × Δt (min)
  ("HRR·min"); interval %HRR = mean of its two endpoints, like TRIMP
- hrr60 = peak − HR 60 s after the peak (§6 / recovery.hrr60), inside the window
- drift = cost / cost of the first good set with the same exercise, weight and reps
"""

from __future__ import annotations

import numpy as np

from willtotrack_research.metrics.heart_rate import percent_hrr
from willtotrack_research.metrics.recovery import hrr60

BASELINE_S = 30.0            # [OUR DESIGN] resolves §6 OPEN "baseline window length"
MIN_BASELINE_SAMPLES = 2
RECOVERY_TAIL_S = 120.0
MAX_GAP_S = 30.0             # sample-density check: no gap longer than this in the window
MIN_WINDOW_SAMPLES = 3
SPIKE_BPM = 25.0             # implausible jump: ≥ 25 bpm between samples ≤ 10 s apart
SPIKE_WITHIN_S = 10.0
DRIFT_FLOOR = 0.05           # [OUR DESIGN] resolves §6 OPEN "drift floor" (HRR·min)

QUALITY_REASONS = {
    "no_start": "No start time — tap the set number ▸ Start set.",
    "sparse_hr": "Too few heart-rate samples during the set.",
    "no_baseline": "No heart rate in the 30 s before the set.",
    "hr_spike": "Implausible heart-rate jump (optical sensor artefact).",
}


def set_costs(sets: list[dict], times_s, hr, hr_rest: float, hr_max: float) -> list[dict]:
    """Per-set metrics for one workout.

    `sets`: completed sets in time order, each {"start_s": float | None, "end_s": float,
    "key": str} — key identifies "the same set" for drift (exercise + weight + reps).
    `times_s`/`hr`: the workout's HR samples, ascending, seconds on the same clock.
    Returns one dict per set: rise_bpm, cost_hrr_min, hrr60_bpm, drift, baseline_bpm, peak_bpm,
    samples (in window), quality (None or a QUALITY_REASONS key).
    """
    t = np.asarray(times_s, dtype=float)
    h = np.asarray(hr, dtype=float)
    if t.shape != h.shape:
        raise ValueError("times_s and hr must have the same length")
    if np.any(np.diff(t) < 0):
        raise ValueError("times_s must be sorted ascending")

    results = []
    for i, s in enumerate(sets):
        nxt = sets[i + 1] if i + 1 < len(sets) else None
        window_end = s["end_s"] + RECOVERY_TAIL_S
        if nxt is not None:
            window_end = min(window_end, nxt["start_s"] if nxt["start_s"] is not None else nxt["end_s"])
        results.append(_one_set(s, window_end, t, h, hr_rest, hr_max))

    reference: dict[str, float] = {}
    for s, r in zip(sets, results):
        if r["quality"] is not None:
            continue
        ref = reference.get(s["key"])
        if ref is None:
            if r["cost_hrr_min"] >= DRIFT_FLOOR:
                reference[s["key"]] = r["cost_hrr_min"]
                r["drift"] = 1.0
        else:
            r["drift"] = r["cost_hrr_min"] / ref
    return results


def _empty(quality: str | None, samples: int = 0) -> dict:
    return {"rise_bpm": None, "cost_hrr_min": None, "hrr60_bpm": None, "drift": None,
            "baseline_bpm": None, "peak_bpm": None, "samples": samples, "quality": quality}


def _one_set(s: dict, window_end: float, t, h, hr_rest: float, hr_max: float) -> dict:
    start, end = s["start_s"], s["end_s"]
    if start is None:
        return _empty("no_start")
    inside = (t >= start) & (t <= window_end)
    ti, hi = t[inside], h[inside]
    working = ti[ti <= end]
    gaps = np.diff(np.concatenate(([start], working, [end]))) if working.size else np.array([end - start])
    if ti.size < MIN_WINDOW_SAMPLES or working.size == 0 or gaps.max() > MAX_GAP_S:
        return _empty("sparse_hr", int(ti.size))
    base = h[(t >= start - BASELINE_S) & (t < start)]
    if base.size < MIN_BASELINE_SAMPLES:
        return _empty("no_baseline", int(ti.size))
    span = (t >= start - BASELINE_S) & (t <= window_end)
    ts, hs = t[span], h[span]
    if ts.size >= 2:
        dt, dh = np.diff(ts), np.abs(np.diff(hs))
        if np.any((dt <= SPIKE_WITHIN_S) & (dh >= SPIKE_BPM)):
            return _empty("hr_spike", int(ti.size))

    baseline = float(base.mean())
    peak = float(hi.max())
    x_base = float(percent_hrr(baseline, hr_rest, hr_max))
    x = percent_hrr(hi, hr_rest, hr_max)
    dt = np.diff(ti)
    keep = (dt > 0) & (dt <= MAX_GAP_S)
    excess = np.maximum(0.0, (x[:-1] + x[1:]) / 2.0 - x_base)
    cost = float(np.sum((dt / 60.0 * excess)[keep]))
    return {"rise_bpm": peak - baseline, "cost_hrr_min": cost,
            "hrr60_bpm": hrr60(t, h, window_start_s=start, window_end_s=window_end),
            "drift": None, "baseline_bpm": baseline, "peak_bpm": peak,
            "samples": int(ti.size), "quality": None}
