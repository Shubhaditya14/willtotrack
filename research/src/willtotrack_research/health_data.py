"""Load parsed Parquet tables and derive per-night / per-day views used by the notebooks."""

from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

from willtotrack_research.parse_export import DEFAULT_OUT

ASLEEP_STAGES = ("asleepcore", "asleepdeep", "asleeprem", "asleepunspecified")
# Sleep segments separated by more than this are different sessions (night vs nap).
SLEEP_SESSION_GAP = pd.Timedelta(hours=3)


def load(name: str, parsed_dir: Path = DEFAULT_OUT) -> pd.DataFrame:
    return pd.read_parquet(parsed_dir / f"{name}.parquet")


def watch_only(df: pd.DataFrame) -> pd.DataFrame:
    """Keep rows recorded by an Apple Watch (drops Bevel, Athlytic, manual entries, ...).

    Health writes the source as "Name’s Apple\u00a0Watch" (non-breaking space), hence \\s.
    """
    return df[df["source"].astype(str).str.contains(r"Apple\sWatch", regex=True)]


def local_time(df: pd.DataFrame, col: str = "start") -> pd.Series:
    """Wall-clock local time (tz-naive) reconstructed from UTC + stored offset."""
    return df[col].dt.tz_convert(None) + pd.to_timedelta(df["utc_offset_min"], unit="m")


def sleep_nights(sleep: pd.DataFrame) -> pd.DataFrame:
    """Group Apple Watch sleep segments into sessions; keep the longest session per wake date.

    Day convention (provisional, see ALGORITHMS.md "Day boundary"): a night belongs to the
    local calendar date on which you woke up.
    """
    s = watch_only(sleep).sort_values("start", ignore_index=True)
    if s.empty:
        return pd.DataFrame()
    new_session = (s["start"] - s["end"].shift()) > SLEEP_SESSION_GAP
    s["session"] = new_session.cumsum()
    s["hours"] = (s["end"] - s["start"]).dt.total_seconds() / 3600

    sessions = s.groupby("session").agg(
        start=("start", "min"), end=("end", "max"), utc_offset_min=("utc_offset_min", "last")
    )
    by_stage = s.pivot_table(
        index="session", columns="stage", values="hours", aggfunc="sum", fill_value=0.0
    )
    sessions = sessions.join(by_stage)
    for stage in (*ASLEEP_STAGES, "awake"):
        if stage not in sessions:
            sessions[stage] = 0.0
    sessions["asleep_h"] = sessions[list(ASLEEP_STAGES)].sum(axis=1)
    sessions["wake_date"] = local_time(sessions, "end").dt.normalize()
    nights = (
        sessions.sort_values("asleep_h")
        .groupby("wake_date")
        .tail(1)
        .sort_values("wake_date")
        .set_index("wake_date")
    )
    nights["n_sessions_that_day"] = sessions.groupby("wake_date").size()
    return nights


def hrv_during_sleep(hrv: pd.DataFrame, nights: pd.DataFrame) -> pd.DataFrame:
    """Attach each HRV sample to the night whose sleep window contains it (NaT if none)."""
    hrv = watch_only(hrv).sort_values("start", ignore_index=True).copy()
    hrv["night"] = pd.NaT
    for wake_date, n in nights.iterrows():
        inside = (hrv["start"] >= n["start"]) & (hrv["start"] <= n["end"])
        hrv.loc[inside, "night"] = wake_date
    hrv["ln_sdnn"] = np.log(hrv["value"])
    return hrv


def sampling_intervals(df: pd.DataFrame) -> pd.Series:
    """Seconds between consecutive samples."""
    return df.sort_values("start")["start"].diff().dt.total_seconds().dropna()


def inside_any(times: pd.Series, windows: pd.DataFrame) -> np.ndarray:
    """Boolean mask: is each timestamp (sorted ascending) inside any [start, end] window?"""
    idx = pd.DatetimeIndex(times)
    mask = np.zeros(len(idx), dtype=bool)
    for w in windows.itertuples():
        mask[idx.searchsorted(w.start, "left") : idx.searchsorted(w.end, "right")] = True
    return mask
