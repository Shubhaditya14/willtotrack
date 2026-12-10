"""scripts/import_exercises.py: name matching, muscle mapping, merge rules, and the committed JSON."""

import importlib.util
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
_spec = importlib.util.spec_from_file_location("import_exercises",
                                               ROOT / "scripts" / "import_exercises.py")
ie = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ie)


def keys(name, equipment):
    return set(ie.dedupe_keys(name, equipment))


def test_names_match_across_word_order_plurals_and_own_equipment():
    assert keys("Zercher Squats", "barbell") & keys("Barbell Zercher Squat", "barbell")
    assert keys("Bent Over Barbell Row", "barbell") & keys("Barbell Bent Over Row", "barbell")
    assert ie.name_tokens("3/4 Sit-Up") == ie.name_tokens("3/4 sit up")


def test_other_equipment_words_keep_exercises_distinct():
    assert not keys("Rack Pull with Bands", "barbell") & keys("Barbell Rack Pull", "barbell")
    assert not keys("Dumbbell Bench Press", "dumbbell") & keys("Barbell Bench Press", "barbell")


def test_display_name():
    assert ie.display_name("barbell full zercher squat (male)") == "Barbell Full Zercher Squat"
    assert ie.display_name("ez barbell spider curl") == "EZ Barbell Spider Curl"
    assert ie.display_name("crunch (hands overhead)") == "Crunch (Hands Overhead)"


def muscles(name, primary, secondary=()):
    return ie.map_muscles(name, list(primary), list(secondary), ie.Review())


def test_delts_resolved_from_name():
    assert muscles("Dumbbell Lateral Raise", ["delts"])[0] == ["side_delts"]
    assert muscles("Dumbbell Bent Over Lateral Raise", ["shoulders"])[0] == ["rear_delts"]
    assert muscles("Barbell Seated Overhead Press", ["delts"])[0] == ["front_delts"]


def test_secondary_shoulders_on_a_pull_are_rear_delts():
    assert muscles("Barbell Bent Over Row", ["upper back"], ["shoulders"])[1] == ["rear_delts"]
    assert muscles("Barbell Bench Press", ["pectorals"], ["shoulders"])[1] == ["front_delts"]


def test_abs_become_obliques_for_rotation_and_side_bends():
    assert muscles("Russian Twist", ["abs"]) == (["obliques"], ["abs"])


def test_unmapped_and_approximate_terms_are_reported():
    review = ie.Review()
    p, s = ie.map_muscles("3/4 Sit-Up", ["abs"], ["hip flexors", "core"], review)
    assert (p, s) == (["abs"], [])          # core -> abs is already primary; hip flexors dropped
    assert "hip flexors" in review.dropped and "core" in review.approx


def record(source, sid, name, equipment="barbell", variant=False, **extra):
    return {"id": f"{source}:{sid}", "source": source, "source_id": sid, "name": name,
            "equipment": equipment, "primary_muscles": ["quads"], "secondary_muscles": [],
            "level": None, "mechanic": None, "force": None, "_model_variant": variant, **extra}


def test_merge_prefers_gif_dataset_and_fills_gaps():
    gv = [record(ie.GV, "0002", "Barbell Zercher Squat", variant=True),
          record(ie.GV, "0001", "Barbell Zercher Squat")]
    fedb = [record(ie.FEDB, "Zercher_Squats", "Zercher Squats", level="expert",
                   secondary_muscles=["glutes"]),
            record(ie.FEDB, "Rack_Pull_with_Bands", "Rack Pull with Bands")]
    out, pairs = ie.merge(gv, fedb)
    by_id = {r["id"]: r for r in out}
    kept = by_id[f"{ie.GV}:0001"]                       # non-variant wins the name
    assert f"{ie.GV}:0002" not in by_id
    assert kept["level"] == "expert" and kept["secondary_muscles"] == ["glutes"]
    assert [m["source_id"] for m in kept["merged_from"]] == ["0002", "Zercher_Squats"]
    assert f"{ie.FEDB}:Rack_Pull_with_Bands" in by_id and len(pairs) == 1


# --- The committed exercises.json (runs without the downloaded datasets) -----------------------

DOC = json.loads(ie.OUT_JSON.read_text())


def test_committed_json_is_consistent():
    ex = DOC["exercises"]
    assert DOC["muscles"] == list(ie.MUSCLES)
    assert len({r["id"] for r in ex}) == len(ex)
    assert len({r["name"].lower() for r in ex}) == len(ex)
    for r in ex:
        assert set(r["primary_muscles"] + r["secondary_muscles"]) <= set(ie.MUSCLES), r["id"]
        assert r["source"] in (ie.GV, ie.FEDB, ie.EXTRA) and r["source_id"]
        if r["demo"] and r["demo"]["kind"] == "gif":
            assert r["demo"]["attribution"] == ie.GYM_VISUAL, r["id"]


def test_committed_json_has_zercher_squat():
    assert any(r["name"] == "Barbell Zercher Squat" for r in DOC["exercises"])


# --- Curated aliases and extras ------------------------------------------------------------------

def test_hyphens_and_apostrophes_do_not_split_duplicates():
    assert ie.name_tokens("Glute-Ham Raise") == ie.name_tokens("Glute Ham Raise")
    assert ie.name_tokens("Farmer's Walk") == ie.name_tokens("Farmers Walk")
    assert ie.name_tokens("Sit-Up") == ie.name_tokens("Situp")


def test_alias_with_wrong_target_name_fails(tmp_path):
    lib = [dict(record(ie.GV, "0001", "Barbell Zercher Squat"), aliases=[])]
    bad = tmp_path / "aliases.json"
    bad.write_text(json.dumps([{"id": f"{ie.GV}:0001", "name": "Back Squat", "aliases": ["x"]}]))
    try:
        ie.apply_aliases(lib, bad)
    except AssertionError as e:
        assert "Back Squat" in str(e)
    else:
        raise AssertionError("a mismatched alias target must fail the import")


def test_extra_must_not_duplicate_a_dataset_name(tmp_path):
    lib = [dict(record(ie.GV, "0001", "Pause Squat"), demo=None)]
    extras = tmp_path / "extras.json"
    extras.write_text(json.dumps([{
        "slug": "pause_squat", "name": "Pause Squat", "equipment": "barbell",
        "primary_muscles": ["quads"], "secondary_muscles": [], "aliases": [], "demo_alias": None,
        "instructions": ["x"]}]))
    try:
        ie.load_extras(lib, extras)
    except AssertionError:
        return
    raise AssertionError("an extra that duplicates a dataset exercise must fail")


def test_committed_json_has_curated_names_and_extras():
    ex = {r["name"]: r for r in DOC["exercises"]}
    assert "Nordic curl" in ex["Natural Glute Ham Raise"]["aliases"]
    assert "Bulgarian split squat" in ex["Dumbbell Single Leg Split Squat"]["aliases"]
    extras = [r for r in DOC["exercises"] if r["source"] == ie.EXTRA]
    assert len(extras) == len(json.loads(ie.EXTRAS_JSON.read_text()))
    by_id = {r["id"]: r for r in DOC["exercises"]}
    for r in extras:
        if r["demo"]:
            assert r["demo"]["kind"] == "alias" and by_id[r["demo"]["ref"]]["demo"]["kind"] in ("gif", "frames")
