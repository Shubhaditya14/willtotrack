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
