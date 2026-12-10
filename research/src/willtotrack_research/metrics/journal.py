"""Journal insights (ALGORITHMS.md §10): yes-vs-no difference in a next-day outcome with a moving
block bootstrap 95% CI, plus streaks and consistency.

Daily data are autocorrelated, so days are resampled in blocks of consecutive days (moving block
bootstrap, Künsch 1989, Ann Stat 17(3):1217-1241) rather than one by one. Block length 7 days and
2,000 resamples are [OUR DESIGN]. The random draws come from SplitMix64 (Steele, Lea & Flood 2014)
with a fixed seed so the Swift port produces identical intervals.
"""

from __future__ import annotations

import math

MIN_PER_GROUP = 10
BLOCK_LENGTH = 7
RESAMPLES = 2000
_MASK = (1 << 64) - 1


class SplitMix64:
    """Tiny deterministic PRNG, bit-identical to WillToTrackAlgorithms.SplitMix64."""

    def __init__(self, seed: int) -> None:
        self.state = seed & _MASK

    def next(self) -> int:
        self.state = (self.state + 0x9E3779B97F4A7C15) & _MASK
        z = self.state
        z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & _MASK
        z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & _MASK
        return z ^ (z >> 31)

    def below(self, n: int) -> int:
        return self.next() % n


def percentile_linear(sorted_values: list[float], q: float) -> float:
    """numpy's default ("linear", type 7) percentile of an already sorted list."""
    position = (len(sorted_values) - 1) * q
    lo = math.floor(position)
    hi = min(lo + 1, len(sorted_values) - 1)
    return sorted_values[lo] + (sorted_values[hi] - sorted_values[lo]) * (position - lo)


def group_difference(is_yes: list[bool], values: list[float], *, block_length: int = BLOCK_LENGTH,
                     resamples: int = RESAMPLES, seed: int = 1) -> dict | None:
    """Mean(outcome | yes) − mean(outcome | no) with a moving-block-bootstrap 95% CI.

    Inputs are one entry per day in date order. None unless both groups have ≥ MIN_PER_GROUP days.
    Resamples where a group ends up empty are skipped; `resamples_used` reports how many counted.
    """
    if len(is_yes) != len(values):
        raise ValueError("is_yes and values must have the same length")
    yes = [v for v, y in zip(values, is_yes) if y]
    no = [v for v, y in zip(values, is_yes) if not y]
    if len(yes) < MIN_PER_GROUP or len(no) < MIN_PER_GROUP:
        return None
    mean_yes, mean_no = _mean(yes), _mean(no)

    n = len(values)
    length = min(block_length, n)
    starts = n - length + 1
    blocks = math.ceil(n / length)
    rng = SplitMix64(seed)
    diffs: list[float] = []
    for _ in range(resamples):
        sum_yes = sum_no = 0.0
        count_yes = count_no = taken = 0
        for _ in range(blocks):
            start = rng.below(starts)
            for i in range(start, start + length):
                if taken == n:
                    break
                if is_yes[i]:
                    sum_yes += values[i]
                    count_yes += 1
                else:
                    sum_no += values[i]
                    count_no += 1
                taken += 1
        if count_yes and count_no:
            diffs.append(sum_yes / count_yes - sum_no / count_no)
    diffs.sort()
    return {
        "mean_yes": mean_yes, "mean_no": mean_no, "difference": mean_yes - mean_no,
        "ci_low": percentile_linear(diffs, 0.025), "ci_high": percentile_linear(diffs, 0.975),
        "n_yes": len(yes), "n_no": len(no), "resamples_used": len(diffs),
    }


def _mean(values: list[float]) -> float:
    total = 0.0
    for v in values:
        total += v
    return total / len(values)


def current_streak(days: list[int], today: int) -> int:
    """Consecutive days ending today (or yesterday, if today isn't logged yet). Days = day numbers."""
    logged = set(days)
    day = today if today in logged else today - 1
    streak = 0
    while day in logged:
        streak += 1
        day -= 1
    return streak


def consistency(days: list[int], first_day: int, today: int) -> float:
    """Share of days in [first_day, today] that were logged "yes"."""
    if today < first_day:
        return 0.0
    hits = {d for d in days if first_day <= d <= today}
    return len(hits) / (today - first_day + 1)
