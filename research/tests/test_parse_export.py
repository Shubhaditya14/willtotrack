"""Parser tests on a tiny synthetic export (no real health data)."""

import io

import pandas as pd

from willtotrack_research.parse_export import stream_export, to_frames

SYNTHETIC = b"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE HealthData [
<!ELEMENT HealthData (ExportDate,Me,(Record|Workout)*)>
]>
<HealthData locale="en_IN">
 <ExportDate value="2026-01-02 08:00:00 +0530"/>
 <Me HKCharacteristicTypeIdentifierDateOfBirth="2000-01-01" HKCharacteristicTypeIdentifierBiologicalSex="HKBiologicalSexMale"/>
 <Record type="HKQuantityTypeIdentifierHeartRate" sourceName="Watch" unit="count/min" startDate="2026-01-01 06:59:00 +0530" endDate="2026-01-01 06:59:00 +0530" value="60">
  <MetadataEntry key="HKMetadataKeyHeartRateMotionContext" value="1"/>
 </Record>
 <Record type="HKQuantityTypeIdentifierHeartRate" sourceName="Watch" unit="count/min" startDate="2026-01-01 07:05:00 +0530" endDate="2026-01-01 07:05:00 +0530" value="140"/>
 <Record type="HKQuantityTypeIdentifierHeartRate" sourceName="Watch" unit="count/min" startDate="2026-01-01 07:40:00 +0530" endDate="2026-01-01 07:40:00 +0530" value="90"/>
 <Record type="HKQuantityTypeIdentifierHeartRateVariabilitySDNN" sourceName="Watch" unit="ms" startDate="2026-01-01 03:00:00 +0530" endDate="2026-01-01 03:01:00 +0530" value="55.5">
  <MetadataEntry key="HKAlgorithmVersion" value="2"/>
  <HeartRateVariabilityMetadataList>
   <InstantaneousBeatsPerMinute bpm="60" time="3:00:01.00 AM"/>
   <InstantaneousBeatsPerMinute bpm="62" time="3:00:02.00 AM"/>
  </HeartRateVariabilityMetadataList>
 </Record>
 <Record type="HKCategoryTypeIdentifierSleepAnalysis" sourceName="Watch" startDate="2026-01-01 01:00:00 +0530" endDate="2026-01-01 02:00:00 +0530" value="HKCategoryValueSleepAnalysisAsleepDeep"/>
 <Record type="HKQuantityTypeIdentifierBasalEnergyBurned" sourceName="Watch" unit="kcal" startDate="2026-01-01 01:00:00 +0530" endDate="2026-01-01 02:00:00 +0530" value="60"/>
 <Workout workoutActivityType="HKWorkoutActivityTypeRunning" duration="30" durationUnit="min" sourceName="Watch" startDate="2026-01-01 07:00:00 +0530" endDate="2026-01-01 07:30:00 +0530">
  <MetadataEntry key="HKTimeZone" value="Asia/Kolkata"/>
  <WorkoutStatistics type="HKQuantityTypeIdentifierHeartRate" average="140" minimum="100" maximum="170" unit="count/min"/>
  <Record type="HKQuantityTypeIdentifierEstimatedWorkoutEffortScore" sourceName="Watch" unit="appleEffortScore" startDate="2026-01-01 07:00:00 +0530" endDate="2026-01-01 07:30:00 +0530" value="6"/>
 </Workout>
</HealthData>
"""


def _frames():
    rows, profile = stream_export(io.BytesIO(SYNTHETIC))
    return to_frames(rows), profile


def test_profile():
    _, profile = _frames()
    assert profile == {
        "export_date": "2026-01-02 08:00:00 +0530",
        "date_of_birth": "2000-01-01",
        "biological_sex": "Male",
    }


def test_heart_rate_utc_and_motion_context():
    frames, _ = _frames()
    hr = frames["heart_rate"]
    assert list(hr["value"]) == [60, 140, 90]
    assert hr["start"].iloc[0] == pd.Timestamp("2026-01-01 01:29:00", tz="UTC")
    assert list(hr["utc_offset_min"]) == [330, 330, 330]
    assert list(hr["motion_context"]) == [1, 0, 0]


def test_hrv_counts_beats():
    frames, _ = _frames()
    hrv = frames["hrv_sdnn"].iloc[0]
    assert hrv["value"] == 55.5 and hrv["n_beats"] == 2 and hrv["algorithm_version"] == "2"


def test_sleep_stage_and_ignored_types():
    frames, _ = _frames()
    assert list(frames["sleep"]["stage"]) == ["asleepdeep"]
    assert "basal_energy" not in frames


def test_workout_and_workout_hr():
    frames, _ = _frames()
    w = frames["workouts"].iloc[0]
    assert w["type"] == "Running" and w["hr_max"] == 170 and w["effort_estimated"] == 6
    assert w["timezone"] == "Asia/Kolkata"
    whr = frames["workout_hr"]
    # Only the 07:05 sample lies inside 07:00–07:30.
    assert list(whr["value"]) == [140] and list(whr["seconds_from_start"]) == [300]
