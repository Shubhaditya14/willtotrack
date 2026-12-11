"""Hand-computed cases for every metric. Expected values are worked out in the comments."""

import math

import numpy as np
import pytest

from willtotrack_research.metrics.heart_rate import hr_max_tanaka, observed_hr_max, percent_hrr
from willtotrack_research.metrics.hrv import hrv_baseline
from willtotrack_research.metrics.load import fitness_fatigue, session_rpe_load
from willtotrack_research.metrics.recovery import hrr60, recovery_score, z_score
from willtotrack_research.metrics.strength import e1rm_brzycki, e1rm_epley
from willtotrack_research.metrics.trimp import banister_trimp, edwards_trimp

approx = pytest.approx


# ---------- shared HR inputs ----------
def test_tanaka():
    assert hr_max_tanaka(22) == approx(192.6)  # 208 − 15.4
    assert hr_max_tanaka(40) == approx(180.0)  # 208 − 28


def test_percent_hrr_clamped():
    # rest 60, max 180 → HRR 120: 120 → 0.5, 50 → clamp 0, 200 → clamp 1
    assert list(percent_hrr([120, 50, 200], 60, 180)) == [0.5, 0.0, 1.0]
    with pytest.raises(ValueError):
        percent_hrr([100], 180, 60)


def test_observed_hr_max_ignores_spikes():
    # pairs: (150,200) spread 50, (200,160) 40, (160,170) 10, (170,171) 1 → only last ok → 170
    assert observed_hr_max([150, 200, 160, 170, 171]) == 170
    assert observed_hr_max([150, 200]) is None


# ---------- §1 TRIMP ----------
def test_banister_constant_hr():
    # 2 min at x = 0.5: male 2·0.5·0.64·e^0.96 = 0.64·2.6116965 = 1.6714857
    r = banister_trimp([0, 60, 120], [120, 120, 120], hr_rest=60, hr_max=180, sex="male")
    assert r.trimp == approx(1.6714857, rel=1e-6) and r.minutes_counted == 2
    # female 2·0.5·0.86·e^0.835 = 0.86·2.3048...
    r = banister_trimp([0, 60, 120], [120, 120, 120], 60, 180, "female")
    assert r.trimp == approx(0.86 * math.exp(0.835), rel=1e-9)


def test_banister_uses_endpoint_mean_and_drops_gaps():
    # interval HR = (60+180)/2 = 120 → x 0.5, 1 min → 0.32·e^0.96
    r = banister_trimp([0, 60], [60, 180], 60, 180, "male")
    assert r.trimp == approx(0.32 * math.exp(0.96))
    # 240 s gap > 120 s is dropped: only the first minute counts
    r = banister_trimp([0, 60, 300], [120, 120, 120], 60, 180, "male")
    assert r.minutes_counted == 1 and r.trimp == approx(0.32 * math.exp(0.96))


def test_banister_validation():
    with pytest.raises(ValueError):
        banister_trimp([0, 60], [100, 100], 60, 180, "unknown")
    with pytest.raises(ValueError):
        banister_trimp([60, 0], [100, 100], 60, 180, "male")
    assert banister_trimp([0], [100], 60, 180, "male").trimp == 0


def test_edwards_zones():
    t = np.arange(0, 601, 60)  # 10 one-minute intervals
    assert edwards_trimp(t, np.full(11, 150), hr_max=200).trimp == 30  # 75% → zone 3
    assert edwards_trimp(t, np.full(11, 95), hr_max=200).trimp == 0  # 47.5% → none
    assert edwards_trimp(t, np.full(11, 100), hr_max=200).trimp == 10  # 50% → zone 1 (inclusive)
    assert edwards_trimp(t, np.full(11, 205), hr_max=200).trimp == 50  # >100% → zone 5


# ---------- §2 fitness–fatigue, §5 sRPE ----------
def test_fitness_fatigue_impulse():
    r = fitness_fatigue([100, 0])
    # day 0: fit 100/42, fat 100/7, form 0;  day 1: form = 2.380952 − 14.285714
    assert r.fitness[0] == approx(2.3809524) and r.fatigue[0] == approx(14.2857143)
    assert r.form[0] == 0 and r.form[1] == approx(-11.9047619)
    assert r.fitness[1] == approx(2.3809524 * 41 / 42) and r.fatigue[1] == approx(14.2857143 * 6 / 7)


def test_fitness_fatigue_steady_state():
    r = fitness_fatigue([50] * 10, initial_fitness=50, initial_fatigue=50)
    assert np.allclose(r.fitness, 50) and np.allclose(r.fatigue, 50) and np.allclose(r.form, 0)
    with pytest.raises(ValueError):
        fitness_fatigue([1, float("nan")])


def test_session_rpe():
    assert session_rpe_load(7, 60) == 420
    with pytest.raises(ValueError):
        session_rpe_load(11, 60)


# ---------- §3 HRV baseline ----------
def test_hrv_baseline_small_windows():
    x = [1.0, 2.0, 3.0, np.nan, 5.0]
    r = hrv_baseline(x, rolling_days=3, rolling_min_days=2, baseline_days=3, baseline_min_days=2)
    # rolling: [1]→nan, [1,2]→1.5, [1,2,3]→2, [2,3,nan]→2.5, [3,nan,5]→4
    assert np.allclose(r.rolling_mean, [np.nan, 1.5, 2.0, 2.5, 4.0], equal_nan=True)
    # baseline over previous 3 days: t2 [1,2] → 1.5 ± sd .7071; t3 [1,2,3] → 2 ± 1; t4 [2,3] → 2.5
    assert np.allclose(r.baseline_mean, [np.nan, np.nan, 1.5, 2.0, 2.5], equal_nan=True)
    assert r.baseline_sd[3] == approx(1.0) and r.baseline_sd[2] == approx(math.sqrt(0.5))
    # t2: 2 > 1.5+0.354 → +1;  t3: 2.5 == upper 2.5 → inside;  t4: 4 > 2.854 → +1
    assert list(r.flag) == [0, 0, 1, 0, 1]
    assert r.lower[3] == approx(1.5) and r.upper[3] == approx(2.5)


# ---------- §4 recovery (draft), §6 HRR60 ----------
def test_z_score():
    assert z_score(12, 10, 1) == 2
    assert z_score(20, 10, 1) == 3  # clamped
    assert z_score(10, 10, 0) is None and z_score(float("nan"), 10, 1) is None


def test_recovery_score():
    assert recovery_score(0, 0, 0).score == approx(50)
    # hrv +1, rhr −1 → +1, sleep +2 → capped 0: mean 2/3 → Φ(0.6667) = 0.74751
    assert recovery_score(1, -1, 2).score == approx(74.751, abs=1e-3)
    # only HRV present: Φ(1) = 0.841345
    assert recovery_score(1, None, None).score == approx(84.1345, abs=1e-3)
    assert recovery_score(None, None, None).score is None


def test_hrr60_interpolates():
    # peak 170 at t=0; HR at 60 s interpolated between (55,150) and (65,130) → 140 → HRR 30
    assert hrr60([0, 55, 65], [170, 150, 130]) == approx(30)
    assert hrr60([0, 60], [170, 140]) == approx(30)  # exact sample at +60 s


def test_hrr60_undefined_cases():
    assert hrr60([0, 30, 90], [170, 150, 130]) is None  # bracket gap 60 s > 15 s
    assert hrr60([0, 55, 65], [170, 150, 130], window_end_s=58) is None  # window too short
    assert hrr60([], []) is None


# ---------- §9 strength ----------
def test_e1rm():
    assert e1rm_epley(100, 5) == approx(116.6667, rel=1e-6)  # 100·(1 + 5/30)
    assert e1rm_brzycki(100, 5) == approx(112.5)  # 100·36/32
    assert e1rm_epley(100, 1) == 100 and e1rm_brzycki(100, 1) == 100
    assert e1rm_epley(100, 10) == approx(e1rm_brzycki(100, 10))  # both 133.33 at 10 reps
    assert e1rm_epley(100, 11) is None and e1rm_brzycki(100, 11) is None
    with pytest.raises(ValueError):
        e1rm_epley(100, 0)


# --- §10 journal insights ---------------------------------------------------------------------

from willtotrack_research.metrics.journal import (  # noqa: E402
    SplitMix64, consistency, current_streak, group_difference, percentile_linear)


def test_splitmix_is_deterministic_and_64_bit():
    a, b = SplitMix64(42), SplitMix64(42)
    draws = [a.next() for _ in range(5)]
    assert draws == [b.next() for _ in range(5)]
    assert all(0 <= d < 2**64 for d in draws) and len(set(draws)) == 5


def test_percentile_matches_numpy_linear():
    values = sorted([3.0, 1.0, 4.0, 1.5, 9.0, 2.6])
    for q in (0.0, 0.025, 0.5, 0.975, 1.0):
        assert percentile_linear(values, q) == pytest.approx(float(np.percentile(values, q * 100)))


def test_group_difference_needs_ten_days_each_side():
    assert group_difference([True] * 9 + [False] * 20, [1.0] * 29) is None
    assert group_difference([True] * 10 + [False] * 10, [1.0] * 20) is not None


def test_group_difference_recovers_a_clear_effect_and_its_ci_covers_it():
    is_yes = [d % 2 == 0 for d in range(80)]
    values = [50.0 + (5.0 if y else 0.0) + ((d * 7919) % 11) / 10 for d, y in enumerate(is_yes)]
    r = group_difference(is_yes, values, resamples=400, seed=3)
    assert r["n_yes"] == r["n_no"] == 40
    assert r["ci_low"] < r["difference"] < r["ci_high"]
    assert 4.0 < r["difference"] < 6.0 and r["ci_low"] > 0


def test_constant_outcome_gives_zero_width_interval():
    r = group_difference([d % 3 == 0 for d in range(45)], [7.0] * 45, resamples=100, seed=1)
    assert r["difference"] == r["ci_low"] == r["ci_high"] == 0.0


def test_streak_and_consistency():
    assert current_streak([10, 11, 12], today=12) == 3
    assert current_streak([9, 10, 11], today=12) == 3          # today not logged yet
    assert current_streak([8, 10, 11, 12], today=12) == 3
    assert current_streak([10], today=12) == 0
    assert consistency([0, 2, 4, 6], first_day=0, today=7) == 0.5
    assert consistency([], first_day=10, today=9) == 0.0


# --- §6 per-set cost ---------------------------------------------------------------------------

from willtotrack_research.fixtures import synthetic_set_session  # noqa: E402
from willtotrack_research.metrics.set_cost import DRIFT_FLOOR, set_costs  # noqa: E402


def _session():
    sets, times, hr = synthetic_set_session()
    return sets, set_costs(sets, times, hr, hr_rest=55.0, hr_max=190.0)


def test_each_quality_problem_gives_a_reason_not_a_number():
    _, out = _session()
    assert [r["quality"] for r in out] == ["no_baseline", None, None, None, "no_start", "sparse_hr", "hr_spike"]
    for r in out:
        if r["quality"] is not None:
            assert r["rise_bpm"] is None and r["cost_hrr_min"] is None and r["hrr60_bpm"] is None


def test_good_sets_have_plausible_rise_cost_and_recovery():
    _, out = _session()
    for r in out[1:4]:
        assert 30 < r["rise_bpm"] < 60 and r["cost_hrr_min"] > DRIFT_FLOOR
        assert r["peak_bpm"] > r["baseline_bpm"] and r["samples"] >= 3
    assert all(r["hrr60_bpm"] > 10 for r in out[1:3])      # exponential recovery, τ = 40 s
    assert out[3]["hrr60_bpm"] is None                       # next set ends 40 s later: no full minute


def test_drift_is_relative_to_the_first_identical_set():
    _, out = _session()
    assert out[1]["drift"] == 1.0
    assert 0.9 < out[2]["drift"] < 1.2                 # same effort
    assert out[3]["drift"] > out[2]["drift"]           # harder third set


def test_next_set_cuts_the_window_so_hrr60_needs_a_full_minute():
    sets = [{"start_s": 30.0, "end_s": 60.0, "key": "a"}, {"start_s": 100.0, "end_s": 130.0, "key": "a"}]
    times = [float(t) for t in range(0, 300, 5)]
    def effort(t, start, end):          # ramp up during the set, recover after (no instant jumps)
        if start <= t <= end:
            return 30.0 * (t - start) / (end - start)
        return 30.0 * math.exp(-(t - end) / 40.0) if t > end else 0.0
    hr = [90.0 + effort(t, 30, 60) + effort(t, 100, 130) for t in times]
    first, second = set_costs(sets, times, hr, hr_rest=55.0, hr_max=190.0)
    assert first["hrr60_bpm"] is None                  # next set starts 40 s after the end
    assert second["hrr60_bpm"] is not None


# --- §1b / §4b Today scores ---------------------------------------------------------------------

from willtotrack_research.metrics.scores import (  # noqa: E402
    sleep_need, sleep_score, srpe_trimp_factor, strain_score)


def test_strain_is_log_scaled_against_my_95th_percentile():
    history = [100.0] * 20 + [0.0] * 70
    r = strain_score(100.0, history)
    assert r["reference"] == 100.0 and r["score"] == pytest.approx(100.0)
    half = strain_score(math.sqrt(101.0) - 1, history)["score"]      # ln(1+x) = ½ ln(101)
    assert half == pytest.approx(50.0)
    assert strain_score(0.0, history)["score"] == 0.0
    assert strain_score(10_000.0, history)["score"] == 100.0           # capped


def test_strain_calibrates_until_14_training_days():
    r = strain_score(50.0, [60.0] * 13 + [0.0] * 50)
    assert r["score"] is None and r["calibrating_remaining"] == 1


def test_sleep_need_has_a_7h_floor_and_ignores_watch_off_nights():
    assert sleep_need([480.0] * 20)["need_min"] == 480.0
    assert sleep_need([360.0] * 20)["need_min"] == 420.0
    r = sleep_need([450.0] * 13 + [60.0] * 30)
    assert r["need_min"] is None and r["calibrating_remaining"] == 1
    assert sleep_score(420.0, 420.0) == 100.0 and sleep_score(None, 420.0) is None


def test_srpe_factor_is_a_fit_through_the_origin():
    pairs = [(s, 0.1 * s) for s in range(100, 1100, 100)]               # exactly TRIMP = 0.1 · sRPE
    assert srpe_trimp_factor(pairs) == pytest.approx(0.1)
    assert srpe_trimp_factor(pairs[:9]) is None


# --- daily_metrics series ------------------------------------------------------------------------

from willtotrack_research.metrics.daily import daily_series  # noqa: E402


def test_daily_series_calibrates_then_scores():
    n = 40
    rows = daily_series(rhr=[52.0 + (d % 3) for d in range(n)],
                        ln_hrv=[4.1 + 0.05 * (d % 4) for d in range(n)],
                        sleep_min=[430.0 + 10 * (d % 5) for d in range(n)],
                        load=[0.0 if d % 3 == 0 else 60.0 + d for d in range(n)])
    assert rows[0]["recovery"] is None and rows[0]["recovery_calibrating"] == 14
    assert rows[13]["recovery"] is None and rows[13]["recovery_calibrating"] == 1
    assert rows[14]["recovery"] is not None and rows[14]["recovery_calibrating"] == 0
    assert rows[0]["strain_score"] is None and rows[0]["strain_calibrating"] == 14
    assert all(0 <= r["strain_score"] <= 100 for r in rows[30:] if r["strain_score"] is not None)
    assert rows[39]["sleep_need"] >= 420 and rows[39]["sleep_score"] is not None


def test_recovery_never_comes_from_rhr_and_sleep_alone():
    n = 30
    rows = daily_series(rhr=[55.0] * n, ln_hrv=[None] * n, sleep_min=[420.0] * n, load=[0.0] * n)
    assert all(r["recovery"] is None for r in rows)


# ---------- §11 structured cardio ----------
from willtotrack_research.metrics.cardio import (  # noqa: E402
    dedupe_overlaps, hr_target_result, hr_zones, pace_target_result, splits, step_windows, time_in_zones,
)


def test_hr_zones_karvonen():
    # rest 50, max 190 → HRR 140: 50% → 120, 60% → 134, 70% → 148, 80% → 162, 90% → 176
    assert hr_zones(50, 190) == approx([120, 134, 148, 162, 176])
    with pytest.raises(ValueError):
        hr_zones(190, 50)
    with pytest.raises(ValueError):
        hr_zones(50, 190, bounds=(0.5, 0.6, 0.6, 0.8, 0.9))


def test_time_in_zones_lower_inclusive_and_gaps():
    lower = [120, 134, 148, 162, 176]
    # intervals (60 s each): HR 100 → below, 120 → Z1 (inclusive), 150 → Z3; a 300 s gap is dropped
    got = time_in_zones([0, 60, 120, 180, 480], [100, 100, 140, 160, 160], lower)
    # interval HRs: 100 (below), 120 (Z1), 150 (Z3), gap dropped
    assert got == approx([60, 60, 0, 60, 0, 0])


def test_splits_with_pause():
    # 2.5 km at a steady 5 min/km in 10 s samples, with a 60 s pause after km 1 (no distance)
    samples, t, d = [], 0.0, 0.0
    while d < 2500 - 1e-9:
        if abs(t - 300) < 1e-9:
            t += 60  # paused 300–360
        samples.append((t, t + 10, 10 * 1000 / 300)); t += 10; d += 10 * 1000 / 300
    out = splits(samples, pauses=[(300, 360)])
    assert [s["index"] for s in out] == [1, 2, 3]
    assert out[0]["seconds"] == approx(300) and out[1]["seconds"] == approx(300)
    assert out[2]["distance_m"] == approx(500, abs=1e-6) and out[2]["seconds"] == approx(150)


def test_step_windows_time_distance_open():
    # 1 km at 4 m/s after a 60 s time step; pause of 30 s inside the time step
    dist = [(t, t + 1, 4.0) for t in range(90, 400)]
    goals = [{"kind": "time", "value": 60}, {"kind": "distance", "value": 1000}, {"kind": "open"}]
    w = step_windows(goals, duration_s=600, pauses=[(20, 50)], distance_samples=dist)
    assert w[0] == approx([0, 90])             # 60 active s + 30 s paused
    assert w[1] == approx([90, 340])           # 1000 m / 4 m/s
    assert w[2] == approx([340, 600])          # last open step runs to the end
    # an open step in the middle loses everything after it; ending early → None
    w = step_windows([{"kind": "open"}, {"kind": "time", "value": 60}], duration_s=600)
    assert w == [None, None]
    assert step_windows([{"kind": "time", "value": 600}, {"kind": "time", "value": 60}], duration_s=300) \
        == [approx([0, 300]), None]


def test_hr_target_skips_lag_and_needs_coverage():
    # 240 s step: lag = min(90, 80) = 80 → scored window 80–240 s. HR 150 until 120 s, then 175.
    t = list(range(0, 241, 10))
    hr = [150 if s < 120 else 175 for s in t]
    r = hr_target_result(t, hr, 0, 240, low=170, high=180)
    # intervals with midpoints 85..235: 85,95,105 → HR 150; 115 → (150+175)/2 = 162.5; 125.. → 175
    assert r["scored_s"] == approx(160)
    assert r["in_fraction"] == approx(120 / 160) and r["below_fraction"] == approx(40 / 160)
    assert r["hit"] is True
    sparse = hr_target_result([0, 200], [175, 175], 0, 240, 170, 180)
    assert sparse["hit"] is None  # the only interval is 200 s long > 120 s gap


def test_pace_target():
    dist = [(t, t + 1, 3.0) for t in range(0, 400)]  # 3 m/s = 333.3 s/km
    r = pace_target_result(dist, [], 0, 400, fast_s_per_km=320, slow_s_per_km=340)
    assert r["pace_s_per_km"] == approx(1000 / 3) and r["hit"] is True
    assert pace_target_result(dist, [], 0, 10, 320, 340)["hit"] is None  # 30 m < 50 m


def test_dedupe_overlaps():
    w = [{"start_s": 0, "end_s": 3600, "coverage": 0.95},        # Watch workout
         {"start_s": 60, "end_s": 3500, "coverage": 0.95},       # same session from another app
         {"start_s": 3000, "end_s": 7200, "coverage": 0.9},      # 600 s overlap of 4200 → kept, excluded part
         {"start_s": -3600, "end_s": 12600, "coverage": 0.1}]    # forgotten-running session
    out = dedupe_overlaps(w)
    assert out[0] == {"duplicate": False, "exclude": []}
    assert out[1]["duplicate"] is True
    assert out[2] == {"duplicate": False, "exclude": [[3000, 3600]]}
    assert out[3]["duplicate"] is False and out[3]["exclude"] == [[0, 7200]]   # 7200 / 16200 < 50%
