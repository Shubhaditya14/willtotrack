"""Stream an Apple Health export (export.xml) into tidy Parquet tables.

The export can be several GB, so we never load it whole: lxml.iterparse walks the file and
each element is cleared as soon as it has been read. The XML is read straight out of
export.zip; nothing is extracted to disk.

Timestamps: Health writes local time with an offset ("2026-06-28 00:06:24 +0530"). We store
`start`/`end` as UTC and keep the offset in minutes (`utc_offset_min`) so local dates can be
reconstructed exactly (DATA_MODEL.md: UTC + local timezone).

Usage:  uv run parse-export [--export data/export.zip] [--out data/parsed]
"""

from __future__ import annotations

import argparse
import json
import time
import zipfile
from collections import defaultdict
from pathlib import Path
from typing import IO

import pandas as pd
from lxml import etree

RESEARCH_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_EXPORT = RESEARCH_ROOT / "data" / "export.zip"
DEFAULT_OUT = RESEARCH_ROOT / "data" / "parsed"

HK_DATE_FORMAT = "%Y-%m-%d %H:%M:%S %z"

# HealthKit type identifier -> (table name, expected unit or None for category types)
QUANTITY_TABLES: dict[str, tuple[str, str | None]] = {
    "HKQuantityTypeIdentifierHeartRate": ("heart_rate", "count/min"),
    "HKQuantityTypeIdentifierRestingHeartRate": ("resting_hr", "count/min"),
    "HKQuantityTypeIdentifierHeartRateVariabilitySDNN": ("hrv_sdnn", "ms"),
    "HKQuantityTypeIdentifierVO2Max": ("vo2max", "mL/min·kg"),
    "HKQuantityTypeIdentifierHeartRateRecoveryOneMinute": ("hr_recovery", "count/min"),
    "HKQuantityTypeIdentifierStepCount": ("steps", "count"),
    "HKQuantityTypeIdentifierDietaryCaffeine": ("caffeine", "mg"),
    "HKQuantityTypeIdentifierNumberOfAlcoholicBeverages": ("alcohol", "count"),
}
SLEEP_TYPE = "HKCategoryTypeIdentifierSleepAnalysis"
SLEEP_STAGE_PREFIX = "HKCategoryValueSleepAnalysis"
WORKOUT_TYPE_PREFIX = "HKWorkoutActivityType"

# HKHeartRateMotionContext: 0 = not set, 1 = sedentary, 2 = active
MOTION_CONTEXT_KEY = "HKMetadataKeyHeartRateMotionContext"


def _open_export_xml(path: Path) -> tuple[IO[bytes], zipfile.ZipFile | None]:
    """Return a binary stream of export.xml from a .zip or a bare .xml file."""
    if path.suffix == ".zip":
        zf = zipfile.ZipFile(path)
        member = next(n for n in zf.namelist() if n.endswith("/export.xml") or n == "export.xml")
        return zf.open(member), zf
    return open(path, "rb"), None


def _metadata(elem: etree._Element) -> dict[str, str]:
    return {m.get("key"): m.get("value") for m in elem.iterfind("MetadataEntry")}


def _row_common(elem: etree._Element) -> dict:
    return {
        "start": elem.get("startDate"),
        "end": elem.get("endDate"),
        "source": elem.get("sourceName"),
    }


def _parse_workout(elem: etree._Element) -> dict:
    row = _row_common(elem)
    meta = _metadata(elem)
    row["type"] = elem.get("workoutActivityType", "").removeprefix(WORKOUT_TYPE_PREFIX)
    row["duration_min"] = float(elem.get("duration") or "nan")
    row["indoor"] = meta.get("HKIndoorWorkout")
    row["timezone"] = meta.get("HKTimeZone")
    for stat in elem.iterfind("WorkoutStatistics"):
        stype = stat.get("type", "")
        if stype.endswith("HeartRate"):
            row["hr_avg"] = float(stat.get("average", "nan"))
            row["hr_min"] = float(stat.get("minimum", "nan"))
            row["hr_max"] = float(stat.get("maximum", "nan"))
        elif stype.endswith("ActiveEnergyBurned"):
            row["active_kcal"] = float(stat.get("sum", "nan"))
        elif stype.endswith("DistanceWalkingRunning") or stype.endswith("DistanceCycling"):
            row["distance_km"] = float(stat.get("sum", "nan"))
    # Effort scores are Records nested inside the Workout element.
    for rec in elem.iterfind("Record"):
        rtype = rec.get("type", "")
        if rtype.endswith("EstimatedWorkoutEffortScore"):
            row["effort_estimated"] = float(rec.get("value", "nan"))
        elif rtype.endswith("WorkoutEffortScore"):
            row["effort_rated"] = float(rec.get("value", "nan"))
    return row


def stream_export(xml: IO[bytes]) -> tuple[dict[str, list[dict]], dict]:
    """Parse export.xml into raw row dicts per table, plus the <Me> profile.

    Rows still hold Health's date strings; `to_frames` converts them.
    """
    rows: dict[str, list[dict]] = defaultdict(list)
    profile: dict = {}
    units_seen: dict[str, set[str]] = defaultdict(set)

    context = etree.iterparse(
        xml,
        events=("end",),
        tag=("Record", "Workout", "Me", "ExportDate"),
        huge_tree=True,
        resolve_entities=False,
        load_dtd=False,
        no_network=True,
    )
    for _, elem in context:
        tag = elem.tag
        if tag == "Record":
            rtype = elem.get("type")
            if rtype in QUANTITY_TABLES:
                table, unit = QUANTITY_TABLES[rtype]
                units_seen[table].add(elem.get("unit"))
                row = _row_common(elem)
                row["value"] = float(elem.get("value"))
                if table == "heart_rate":
                    ctx = _metadata(elem).get(MOTION_CONTEXT_KEY)
                    row["motion_context"] = int(ctx) if ctx is not None else 0
                elif table == "hrv_sdnn":
                    beats = elem.find("HeartRateVariabilityMetadataList")
                    row["n_beats"] = len(beats) if beats is not None else 0
                    row["algorithm_version"] = _metadata(elem).get("HKAlgorithmVersion")
                rows[table].append(row)
            elif rtype == SLEEP_TYPE:
                row = _row_common(elem)
                row["stage"] = (
                    elem.get("value", "").removeprefix(SLEEP_STAGE_PREFIX).lower()
                )
                rows["sleep"].append(row)
        elif tag == "Workout":
            rows["workouts"].append(_parse_workout(elem))
        elif tag == "Me":
            profile["date_of_birth"] = elem.get("HKCharacteristicTypeIdentifierDateOfBirth")
            profile["biological_sex"] = elem.get(
                "HKCharacteristicTypeIdentifierBiologicalSex", ""
            ).removeprefix("HKBiologicalSex")
        elif tag == "ExportDate":
            profile["export_date"] = elem.get("value")

        # Free memory. Only drop siblings of top-level elements: children of a <Workout>
        # (statistics, nested records) must survive until the Workout itself ends.
        parent = elem.getparent()
        if parent is not None and parent.getparent() is None:
            elem.clear()
            while elem.getprevious() is not None:
                del parent[0]

    for table, unit in ((t, u) for t, u in QUANTITY_TABLES.values()):
        unexpected = units_seen.get(table, set()) - {unit}
        if unexpected:
            raise ValueError(f"{table}: unexpected unit(s) {unexpected}, expected {unit!r}")
    return rows, profile


def _convert_dates(df: pd.DataFrame) -> pd.DataFrame:
    """Health date strings -> UTC timestamps + offset minutes from the start date."""
    offsets = df["start"].str[-5:]
    sign = offsets.str[0].map({"+": 1, "-": -1})
    df["utc_offset_min"] = sign * (
        offsets.str[1:3].astype(int) * 60 + offsets.str[3:5].astype(int)
    )
    for col in ("start", "end"):
        df[col] = pd.to_datetime(df[col], format=HK_DATE_FORMAT, utc=True)
    return df


def to_frames(rows: dict[str, list[dict]]) -> dict[str, pd.DataFrame]:
    frames: dict[str, pd.DataFrame] = {}
    for table in [*(t for t, _ in QUANTITY_TABLES.values()), "sleep", "workouts"]:
        df = pd.DataFrame(rows.get(table, []))
        if df.empty:
            frames[table] = df
            continue
        df = _convert_dates(df).sort_values("start", ignore_index=True)
        df["source"] = df["source"].astype("category")
        frames[table] = df
    if not frames["workouts"].empty:
        frames["workouts"].insert(0, "workout_id", range(len(frames["workouts"])))
    frames["workout_hr"] = workout_hr(frames["heart_rate"], frames["workouts"])
    return frames


def workout_hr(heart_rate: pd.DataFrame, workouts: pd.DataFrame) -> pd.DataFrame:
    """HR samples whose timestamp falls inside each workout [start, end]."""
    cols = ["workout_id", "start", "value", "source", "seconds_from_start"]
    if heart_rate.empty or workouts.empty:
        return pd.DataFrame(columns=cols)
    hr = heart_rate.sort_values("start", ignore_index=True)
    times = pd.DatetimeIndex(hr["start"])
    parts = []
    for w in workouts.itertuples():
        lo = times.searchsorted(w.start, side="left")
        hi = times.searchsorted(w.end, side="right")
        if hi <= lo:
            continue
        seg = hr.iloc[lo:hi][["start", "value", "source"]].copy()
        seg.insert(0, "workout_id", w.workout_id)
        seg["seconds_from_start"] = (seg["start"] - w.start).dt.total_seconds()
        parts.append(seg)
    return pd.concat(parts, ignore_index=True) if parts else pd.DataFrame(columns=cols)


def parse(export_path: Path, out_dir: Path) -> dict[str, pd.DataFrame]:
    t0 = time.perf_counter()
    stream, zf = _open_export_xml(export_path)
    try:
        rows, profile = stream_export(stream)
    finally:
        stream.close()
        if zf is not None:
            zf.close()
    frames = to_frames(rows)

    out_dir.mkdir(parents=True, exist_ok=True)
    for name, df in frames.items():
        df.to_parquet(out_dir / f"{name}.parquet", index=False)
    (out_dir / "profile.json").write_text(json.dumps(profile, indent=2) + "\n")

    print(f"Parsed {export_path.name} in {time.perf_counter() - t0:.1f} s -> {out_dir}")
    for name, df in frames.items():
        span = ""
        if not df.empty and "start" in df:
            span = f"  {df['start'].min():%Y-%m-%d} → {df['start'].max():%Y-%m-%d}"
        print(f"  {name:<12} {len(df):>8,} rows{span}")
    return frames


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--export", type=Path, default=DEFAULT_EXPORT, help="export.zip or export.xml")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    args = ap.parse_args()
    parse(args.export, args.out)


if __name__ == "__main__":
    main()
