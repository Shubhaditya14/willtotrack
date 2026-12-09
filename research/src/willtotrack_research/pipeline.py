"""Glue: parsed Parquet tables → per-workout and per-day metric tables (uses pandas).

Everything here is bookkeeping (dates, joins, windows); the math lives in `metrics/`.
"""

from __future__ import annotations

import json

import numpy as np
import pandas as pd

from willtotrack_research import health_data as hd
from willtotrack_research.metrics.heart_rate import hr_max_tanaka, observed_hr_max
from willtotrack_research.metrics.hrv import hrv_baseline
from willtotrack_research.metrics.load import fitness_fatigue
from willtotrack_research.metrics.recovery import recovery_score, z_score
from willtotrack_research.metrics.trimp import banister_trimp, edwards_trimp
from willtotrack_research.parse_export import DEFAULT_OUT

SETTINGS_PATH = DEFAULT_OUT.parent / "settings.json"  # gitignored: {"biological_sex": "male"|"female"}

MIN_HR_COVERAGE = 0.5  # workouts with HR covering < 50% of duration are flagged
BASELINE_DAYS, BASELINE_MIN_DAYS = 60, 14  # RHR / sleep baselines mirror the HRV baseline


def biological_sex() -> str:
    """Personal setting for the Banister constants (Health has it as "not set")."""
    if not SETTINGS_PATH.exists():
        raise FileNotFoundError(
            f'Create {SETTINGS_PATH} with {{"biological_sex": "male"}} or "female" (gitignored).'
        )
    sex = json.loads(SETTINGS_PATH.read_text())["biological_sex"]
    if sex not in ("male", "female"):
        raise ValueError(f"biological_sex must be 'male' or 'female', got {sex!r}")
    return sex


def age_on(date: pd.Timestamp, dob: str) -> float:
    return (date - pd.Timestamp(dob)).days / 365.25


def daily_rhr() -> pd.Series:
    rhr = hd.watch_only(hd.load("resting_hr"))
    return rhr.groupby(hd.local_time(rhr).dt.normalize())["value"].mean().asfreq("D")


def hr_max_estimate(workout_hr: pd.DataFrame) -> float | None:
    """Highest spike-filtered HR across all workouts."""
    vals = [observed_hr_max(g["value"].to_numpy()) for _, g in workout_hr.groupby("workout_id")]
    vals = [v for v in vals if v is not None]
    return max(vals) if vals else None


def workout_trimp(hr_max: float, rhr: pd.Series) -> pd.DataFrame:
    """Banister (both constant sets) + Edwards TRIMP per workout, with HR coverage."""
    workouts = hd.load("workouts")
    whr = hd.load("workout_hr")
    hr_rest_7d = rhr.rolling(7, min_periods=1).median()  # 7-day rolling median (Shared inputs)
    rows = []
    for w in workouts.itertuples():
        g = whr[whr["workout_id"] == w.workout_id]
        date = (w.start.tz_convert(None) + pd.Timedelta(minutes=w.utc_offset_min)).normalize()
        hr_rest = hr_rest_7d.asof(date)
        t, h = g["seconds_from_start"].to_numpy(), g["value"].to_numpy()
        male = banister_trimp(t, h, hr_rest, hr_max, "male")
        row = {
            "workout_id": w.workout_id, "date": date, "type": w.type, "source": str(w.source),
            "duration_min": w.duration_min, "hr_rest": hr_rest,
            "trimp_m": male.trimp,
            "trimp_f": banister_trimp(t, h, hr_rest, hr_max, "female").trimp,
            "edwards": edwards_trimp(t, h, hr_max).trimp,
            "hr_coverage": male.minutes_counted / w.duration_min if w.duration_min else 0.0,
        }
        row["low_hr_coverage"] = row["hr_coverage"] < MIN_HR_COVERAGE
        rows.append(row)
    return pd.DataFrame(rows)


def _prev_window_stats(s: pd.Series) -> tuple[pd.Series, pd.Series]:
    """Mean/SD over the previous BASELINE_DAYS days (today excluded), like hrv_baseline."""
    prev = s.shift(1).rolling(BASELINE_DAYS, min_periods=BASELINE_MIN_DAYS)
    return prev.mean(), prev.std(ddof=1)


def daily_metrics(sex_for_load: str | None = None) -> tuple[pd.DataFrame, pd.DataFrame, dict]:
    sex_for_load = sex_for_load or biological_sex()
    profile = json.loads((DEFAULT_OUT / "profile.json").read_text())
    rhr = daily_rhr()
    hr_max_obs = hr_max_estimate(hd.load("workout_hr"))
    hr_max_age = hr_max_tanaka(age_on(rhr.index.max(), profile["date_of_birth"]))
    hr_max = hr_max_obs or hr_max_age
    wk = workout_trimp(hr_max, rhr)

    nights = hd.sleep_nights(hd.load("sleep"))
    hrv = hd.hrv_during_sleep(hd.load("hrv_sdnn"), nights)
    ln_hrv = hrv.dropna(subset=["night"]).groupby("night")["ln_sdnn"].mean()

    days = pd.date_range(min(rhr.index.min(), nights.index.min()), rhr.index.max(), freq="D")
    df = pd.DataFrame(index=days)
    col = "trimp_m" if sex_for_load == "male" else "trimp_f"
    for c in ("trimp_m", "trimp_f", "edwards"):
        df[c] = wk.groupby("date")[c].sum().reindex(days, fill_value=0.0)
    ff = fitness_fatigue(df[col].to_numpy())
    df["fitness"], df["fatigue"], df["form"] = ff.fitness, ff.fatigue, ff.form
    ff_alt = fitness_fatigue(df["trimp_f" if col == "trimp_m" else "trimp_m"].to_numpy())
    df["fitness_alt_sex"], df["fatigue_alt_sex"] = ff_alt.fitness, ff_alt.fatigue

    df["ln_hrv"] = ln_hrv.reindex(days)
    hb = hrv_baseline(df["ln_hrv"].to_numpy())
    df["hrv_7d"], df["hrv_base"], df["hrv_sd"] = hb.rolling_mean, hb.baseline_mean, hb.baseline_sd
    df["hrv_lower"], df["hrv_upper"], df["hrv_flag"] = hb.lower, hb.upper, hb.flag

    df["rhr"] = rhr.reindex(days)
    df["rhr_base"], df["rhr_sd"] = _prev_window_stats(df["rhr"])
    df["sleep_h"] = nights["asleep_h"].reindex(days)
    df["sleep_base"], df["sleep_sd"] = _prev_window_stats(df["sleep_h"])

    rec = []
    for r in df.itertuples():
        res = recovery_score(
            z_score(r.ln_hrv, r.hrv_base, r.hrv_sd),
            z_score(r.rhr, r.rhr_base, r.rhr_sd),
            z_score(r.sleep_h, r.sleep_base, r.sleep_sd),
        )
        rec.append({"recovery": res.score, **{f"z_{k}": v for k, v in res.components.items()}})
    df = df.join(pd.DataFrame(rec, index=df.index))
    info = {"hr_max_observed": hr_max_obs, "hr_max_tanaka": hr_max_age, "hr_max_used": hr_max,
            "load_constants": sex_for_load, "profile": profile}
    return df, wk, info
