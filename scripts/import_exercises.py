"""Build the app's bundled exercise library from two open datasets.

    python3 scripts/import_exercises.py            # clone (if needed), merge, write JSON + media
    python3 scripts/import_exercises.py --no-media # JSON only

Inputs (shallow-cloned into scripts/.downloads/, gitignored, treated as data only — nothing in
them is executed):
  - hasaneyldrm/exercises-dataset  text MIT; media © Gym visual (180×180, attribution required,
                                   NOT licensed to us — media stays out of git)
  - yuhonas/free-exercise-db       Unlicense (public domain), two photos per exercise

Curated, committed inputs (WillToTrack's own data, [OUR DESIGN]):
  - scripts/exercise_aliases.json  common gym names for dataset exercises ("Nordic curl" ->
                                   Natural Glute Ham Raise); each entry repeats the target name so
                                   a wrong id fails the import
  - scripts/exercise_extras.json   common exercises missing from both datasets (source
                                   "willtotrack"); demo_alias borrows another exercise's demo

Outputs:
  - ios/WillToTrack/Resources/exercises.json   committed (text data only)
  - ios/WillToTrack/ExerciseMedia/             gitignored; Xcode bundles it on this Mac

Muscles are mapped onto the 20-muscle taxonomy in docs/DATA_MODEL.md. Anything dropped or mapped
by judgment is printed for review. Media files are copied byte-for-byte (never resized).
Standard library only.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import subprocess
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOWNLOADS = ROOT / "scripts" / ".downloads"
OUT_JSON = ROOT / "ios" / "WillToTrack" / "Resources" / "exercises.json"
OUT_MEDIA = ROOT / "ios" / "WillToTrack" / "ExerciseMedia"

GV, FEDB, EXTRA = "hasaneyldrm", "free-exercise-db", "willtotrack"
ALIASES_JSON = ROOT / "scripts" / "exercise_aliases.json"
EXTRAS_JSON = ROOT / "scripts" / "exercise_extras.json"
REPOS = {
    GV: ("https://github.com/hasaneyldrm/exercises-dataset.git", "exercises-dataset"),
    FEDB: ("https://github.com/yuhonas/free-exercise-db.git", "free-exercise-db"),
}
GYM_VISUAL = "© Gym visual — https://gymvisual.com/"

# --- Taxonomy (docs/DATA_MODEL.md) -------------------------------------------------------------

MUSCLES = (
    "quads", "hamstrings", "glutes", "adductors", "abductors", "calves",
    "chest", "lats", "upper_back", "traps", "lower_back",
    "front_delts", "side_delts", "rear_delts",
    "biceps", "triceps", "forearms",
    "abs", "obliques", "neck",
)
DELTS = "delts"  # placeholder resolved per exercise by resolve_delts()

DIRECT = {  # source term -> taxonomy (exact anatomical match)
    "quads": "quads", "quadriceps": "quads", "hamstrings": "hamstrings", "glutes": "glutes",
    "adductors": "adductors", "abductors": "abductors", "calves": "calves",
    "chest": "chest", "pectorals": "chest", "upper chest": "chest",
    "lats": "lats", "latissimus dorsi": "lats", "upper back": "upper_back",
    "traps": "traps", "trapezius": "traps", "lower back": "lower_back",
    "biceps": "biceps", "triceps": "triceps", "forearms": "forearms",
    "abs": "abs", "abdominals": "abs", "lower abs": "abs", "obliques": "obliques", "neck": "neck",
    "rear deltoids": "rear_delts",
    "delts": DELTS, "deltoids": DELTS, "shoulders": DELTS,
}
APPROX = {  # source term -> taxonomy by judgment; printed for review
    "spine": "lower_back", "middle back": "upper_back", "rhomboids": "upper_back",
    "back": "upper_back", "core": "abs", "serratus anterior": "chest", "brachialis": "biceps",
    "rotator cuff": "rear_delts", "levator scapulae": "neck", "sternocleidomastoid": "neck",
    "soleus": "calves", "groin": "adductors", "inner thighs": "adductors",
    "wrists": "forearms", "wrist flexors": "forearms", "wrist extensors": "forearms",
    "hands": "forearms", "grip muscles": "forearms",
}
NO_MUSCLE = {"cardiovascular system"}  # cardio records legitimately have no muscle

REAR_KW = ("rear", "reverse fly", "reverse flye", "revers fly", "face pull", "external rotation",
           "external shoulder rotation", "bent over lateral", "bent-over lateral", "t-raise",
           "reverse pec", "back fly", "reverse machine fly", "pull apart", "row to neck")
SIDE_KW = ("lateral", "side raise", "upright", "y-raise", "y raise", "iron cross", "full can",
           "scaption", "crucifix")
FRONT_KW = ("front", "forward raise", "press", "push", "overhead",
            "arnold", "military", "pike", "handstand", "thruster", "snatch", "jerk", "clean",
            "internal rotation", "incline raise", "skier")
OBLIQUE_KW = ("oblique", "twist", "side bend", "side plank", "side bridge", "woodchop",
              "wood chop", "windmill", "russian", "side crunch", "bicycle", "cross body crunch",
              "crossover crunch", "side jackknife", "pallof")
PULL_MUSCLES = {"lats", "upper_back", "traps", "rear_delts"}

# --- Equipment / category ------------------------------------------------------------------------

EQUIPMENT = {
    "barbell": "barbell", "olympic barbell": "barbell", "ez barbell": "ez_bar",
    "e-z curl bar": "ez_bar", "trap bar": "trap_bar", "dumbbell": "dumbbell",
    "kettlebell": "kettlebell", "kettlebells": "kettlebell", "cable": "cable",
    "leverage machine": "machine", "machine": "machine", "sled machine": "machine",
    "smith machine": "smith_machine", "band": "band", "bands": "band", "resistance band": "band",
    "body weight": "bodyweight", "body only": "bodyweight", None: "bodyweight",
    "medicine ball": "medicine_ball", "stability ball": "exercise_ball",
    "exercise ball": "exercise_ball", "roller": "foam_roller", "foam roll": "foam_roller",
    "upper body ergometer": "cardio_machine", "skierg machine": "cardio_machine",
    "stationary bike": "cardio_machine", "elliptical machine": "cardio_machine",
    "stepmill machine": "cardio_machine",
    "weighted": "other", "assisted": "other", "rope": "other", "bosu ball": "other",
    "wheel roller": "other", "hammer": "other", "tire": "other", "other": "other",
}
FEDB_CATEGORY = {
    "strength": "strength", "powerlifting": "strength", "olympic weightlifting": "olympic",
    "strongman": "strongman", "plyometrics": "plyometrics", "stretching": "stretching",
    "cardio": "cardio",
}

# --- Name normalization (de-duplication key) -----------------------------------------------------

# Words naming a record's OWN equipment are ignored when matching ("Barbell Zercher Squat" ==
# "Zercher Squats" if both are barbell); other equipment words still count ("Rack Pull with Bands"
# on a barbell stays distinct from "Barbell Rack Pull").
EQUIPMENT_WORDS = {
    "barbell": {"barbell", "bar"}, "ez_bar": {"ez", "barbell", "bar"},
    "trap_bar": {"trap", "bar", "barbell"}, "dumbbell": {"dumbbell"},
    "kettlebell": {"kettlebell"}, "cable": {"cable"}, "machine": {"lever", "leverage", "machine"},
    "smith_machine": {"smith", "machine"}, "band": {"band"},
    "bodyweight": {"bodyweight", "body", "weight"}, "other": {"weighted"},
}
STOPWORDS = {"the", "with", "on", "a", "of", "to", "and", "in", "male", "female"}
COMPOUNDS = {"sit up": "situp", "push up": "pushup", "pull up": "pullup", "chin up": "chinup",
             "step up": "stepup", "flyes": "fly", "flye": "fly"}


def name_tokens(name: str, ignore: frozenset[str] | set[str] = frozenset()) -> frozenset[str]:
    """Order-insensitive word set without punctuation, simple plurals or `ignore` words."""
    s = name.lower().replace("3/4", "34").replace("3_4", "34").replace("e-z", "ez")
    s = re.sub(r"['’]", "", s).replace("-", " ")    # farmer's -> farmers, glute-ham -> glute ham
    for a, b in COMPOUNDS.items():
        s = s.replace(a, b)                         # sit up -> situp (also from sit-up)
    s = re.sub(r"[^a-z0-9. ]+", " ", s).replace("v. ", "v")
    out = set()
    for w in s.split():
        w = w.strip(".")
        if len(w) > 3 and w.endswith("s") and not w.endswith("ss"):
            w = w[:-1]                              # squats -> squat
        if w and w not in STOPWORDS and w not in ignore:
            out.add(w)
    return frozenset(out)


def dedupe_keys(name: str, equipment: str) -> list[tuple]:
    """Two records match if their full names match (equipment labels differ between datasets),
    or if they share equipment and match once that equipment's own words are ignored."""
    return [("name", name_tokens(name)),
            ("equipment", equipment, name_tokens(name, EQUIPMENT_WORDS.get(equipment, set())))]


SMALL_WORDS = {"with", "on", "to", "of", "and", "a", "the", "in", "at", "for", "or", "vs"}


def display_name(name: str) -> str:
    """'barbell full zercher squat (male)' -> 'Barbell Full Zercher Squat'."""
    name = re.sub(r"\s*\((male|female)\)", "", name).strip()
    words = []
    for i, w in enumerate(name.split()):
        if i and w in SMALL_WORDS:
            words.append(w)
        elif w.lower() in ("ez", "jm"):
            words.append(w.upper())
        else:
            words.append("-".join(re.sub(r"^(\W*)(\w)", lambda m: m[1] + m[2].upper(), p)
                                  for p in w.split("-")))
    return " ".join(words)


# --- Muscle mapping ------------------------------------------------------------------------------


class Review:
    """Collects everything a human should look at."""

    def __init__(self) -> None:
        self.dropped: dict[str, Counter] = defaultdict(Counter)       # term -> example names
        self.approx: dict[str, Counter] = defaultdict(Counter)
        self.delt_default: list[str] = []
        self.secondary_delt_rule: Counter = Counter()
        self.obliques: list[str] = []

    def print(self) -> None:
        print("\n== Muscle terms NOT mapped (dropped) ==")
        for term, ex in sorted(self.dropped.items(), key=lambda kv: -sum(kv[1].values())):
            print(f"  {term!r:24} ×{sum(ex.values()):<4} e.g. {', '.join(list(ex)[:3])}")
        print("\n== Muscle terms mapped by judgment (approximate) ==")
        for term, ex in sorted(self.approx.items(), key=lambda kv: -sum(kv[1].values())):
            target = APPROX[term]
            print(f"  {term!r:24} -> {target:11} ×{sum(ex.values()):<4} e.g. {', '.join(list(ex)[:2])}")
        print(f"\n== Primary 'shoulders/delts' with no name cue -> front_delts ({len(self.delt_default)}) ==")
        for n in self.delt_default:
            print(f"  {n}")
        print("\n== Secondary 'shoulders/delts' resolution ==")
        for rule, n in self.secondary_delt_rule.most_common():
            print(f"  {rule:38} ×{n}")
        print(f"\n== abs -> obliques by name ({len(self.obliques)}) ==")
        print("  " + ", ".join(self.obliques[:25]) + (" …" if len(self.obliques) > 25 else ""))


def resolve_delts(name: str) -> str | None:
    n = name.lower()
    for kw, muscle in ((REAR_KW, "rear_delts"), (SIDE_KW, "side_delts"), (FRONT_KW, "front_delts")):
        if any(k in n for k in kw):
            return muscle
    return None


def map_terms(terms: list[str], name: str, review: Review) -> list[str]:
    out = []
    for t in terms:
        t = t.strip().lower()
        if t in NO_MUSCLE:
            continue
        if t in DIRECT:
            out.append(DIRECT[t])
        elif t in APPROX:
            review.approx[t][name] += 1
            out.append(APPROX[t])
        else:
            review.dropped[t][name] += 1
    return out


def map_muscles(name: str, primary_terms: list[str], secondary_terms: list[str],
                review: Review) -> tuple[list[str], list[str]]:
    primary = map_terms(primary_terms, name, review)
    secondary = map_terms(secondary_terms, name, review)

    cue = resolve_delts(name)
    if DELTS in primary:
        if cue is None:
            review.delt_default.append(name)
        primary = [cue or "front_delts" if m == DELTS else m for m in primary]
    if DELTS in secondary:
        if cue:
            rule, muscle = "name cue", cue
        elif PULL_MUSCLES & set(primary):
            rule, muscle = "pulling exercise -> rear_delts", "rear_delts"
        else:
            rule, muscle = "default -> front_delts", "front_delts"
        review.secondary_delt_rule[rule] += 1
        secondary = [muscle if m == DELTS else m for m in secondary]

    if "abs" in primary and any(k in name.lower() for k in OBLIQUE_KW):
        review.obliques.append(name)
        primary = ["obliques" if m == "abs" else m for m in primary]
        secondary = ["abs", *secondary]

    primary = list(dict.fromkeys(primary))
    secondary = [m for m in dict.fromkeys(secondary) if m not in primary]
    assert set(primary + secondary) <= set(MUSCLES), (name, primary, secondary)
    return primary, secondary


# --- Loading -------------------------------------------------------------------------------------


def ensure_clone(source: str, downloads: Path) -> Path:
    url, folder = REPOS[source]
    path = downloads / folder
    if not path.exists():
        downloads.mkdir(parents=True, exist_ok=True)
        subprocess.run(["git", "clone", "--depth", "1", "--quiet", url, str(path)], check=True)
    return path


def revision(path: Path) -> str:
    return subprocess.run(["git", "-C", str(path), "rev-parse", "HEAD"],
                          capture_output=True, text=True, check=True).stdout.strip()


def safe(s: str) -> str:
    return re.sub(r"[^A-Za-z0-9_-]+", "_", s)


def load_gv(path: Path, review: Review) -> list[dict]:
    out = []
    for r in json.loads((path / "data" / "exercises.json").read_text()):
        name = display_name(r["name"])
        primary, secondary = map_muscles(name, [r["target"]], r["secondary_muscles"], review)
        category = ("cardio" if r["body_part"] == "cardio"
                    else "stretching" if "stretch" in name.lower() else "strength")
        out.append({
            "id": f"{GV}:{r['id']}", "source": GV, "source_id": r["id"], "name": name,
            "category": category, "equipment": EQUIPMENT[r["equipment"]],
            "primary_muscles": primary, "secondary_muscles": secondary,
            "level": None, "mechanic": None, "force": None,
            "instructions": r["instruction_steps"]["en"],
            "demo": {"kind": "gif", "files": [f"gv_{r['id']}.gif"],
                     "thumbnail": f"gv_{r['id']}_thumb.jpg", "attribution": r["attribution"]},
            "_model_variant": bool(re.search(r"\((male|female)\)", r["name"])),
            "_media": [(path / r["gif_url"], f"gv_{r['id']}.gif"),
                       (path / r["image"], f"gv_{r['id']}_thumb.jpg")],
        })
        assert r["attribution"] == GYM_VISUAL, r["id"]
    return out


def load_fedb(path: Path, review: Review) -> list[dict]:
    out = []
    for r in json.loads((path / "dist" / "exercises.json").read_text()):
        primary, secondary = map_muscles(r["name"], r["primaryMuscles"], r["secondaryMuscles"],
                                         review)
        files = [f"fedb_{safe(r['id'])}_{i}.jpg" for i in range(len(r["images"]))]
        out.append({
            "id": f"{FEDB}:{r['id']}", "source": FEDB, "source_id": r["id"], "name": r["name"],
            "category": FEDB_CATEGORY[r["category"]], "equipment": EQUIPMENT[r["equipment"]],
            "primary_muscles": primary, "secondary_muscles": secondary,
            "level": r["level"], "mechanic": r["mechanic"], "force": r["force"],
            "instructions": r["instructions"],
            "demo": {"kind": "frames", "files": files, "thumbnail": files[0], "attribution": None}
            if files else None,
            "_media": [(path / "exercises" / img, f) for img, f in zip(r["images"], files)],
        })
    return out


# --- Merge ---------------------------------------------------------------------------------------


def merge(gv: list[dict], fedb: list[dict]) -> tuple[list[dict], list[tuple[str, str]]]:
    """Prefer the hasaneyldrm record; fill its gaps from the matching free-exercise-db record.

    hasaneyldrm repeats some names (alternate GIFs, "(female)" model variants): keep one per
    display name — no model-variant tag first, then lowest id — and list the others in merged_from.
    """
    kept: dict[str, dict] = {}
    for r in sorted(gv, key=lambda r: (r["_model_variant"], r["source_id"])):
        r["merged_from"] = []
        first = kept.setdefault(r["name"].lower(), r)
        if first is not r:
            first["merged_from"].append({"source": r["source"], "source_id": r["source_id"]})
    by_key: dict[tuple, dict] = {}
    for r in kept.values():
        for k in dedupe_keys(r["name"], r["equipment"]):
            by_key.setdefault(k, r)

    merged, pairs, absorbed = list(kept.values()), [], set()
    for f in fedb:
        g = next((by_key[k] for k in dedupe_keys(f["name"], f["equipment"]) if k in by_key), None)
        if g is None or g["id"] in absorbed:
            merged.append(f)
            continue
        absorbed.add(g["id"])
        g["merged_from"].append({"source": f["source"], "source_id": f["source_id"]})
        for k in ("level", "mechanic", "force"):
            g[k] = g[k] or f[k]
        if not g["secondary_muscles"]:
            g["secondary_muscles"] = [m for m in f["secondary_muscles"]
                                      if m not in g["primary_muscles"]]
        pairs.append((g["name"], f["name"]))
    for r in merged:
        r.setdefault("merged_from", [])
    return merged, pairs


# --- Output --------------------------------------------------------------------------------------


def gv_license_text(path: Path) -> str:
    text = (path / "LICENSE").read_text()
    return text.split("-" * 20)[0].strip()   # MIT part only (the media exception follows)


# --- Curated additions ---------------------------------------------------------------------------


def load_extras(exercises: list[dict], path: Path = EXTRAS_JSON) -> list[dict]:
    """Exercises missing from both datasets, from scripts/exercise_extras.json."""
    by_id = {r["id"]: r for r in exercises}
    names = {r["name"].lower() for r in exercises}
    out = []
    for e in json.loads(path.read_text()):
        assert e["name"].lower() not in names, f"extra {e['name']!r} duplicates an existing name"
        assert e["equipment"] in set(EQUIPMENT.values()), (e["name"], e["equipment"])
        assert set(e["primary_muscles"] + e["secondary_muscles"]) <= set(MUSCLES), e["name"]
        demo = None
        if e["demo_alias"]:
            target = by_id.get(e["demo_alias"])
            assert target and target["demo"], f"{e['name']}: demo_alias {e['demo_alias']} has no demo"
            demo = {"kind": "alias", "ref": target["id"], "files": [],
                    "thumbnail": target["demo"]["thumbnail"], "attribution": None}
        names.add(e["name"].lower())
        out.append({
            "id": f"{EXTRA}:{e['slug']}", "source": EXTRA, "source_id": e["slug"],
            "name": e["name"], "category": "strength", "equipment": e["equipment"],
            "primary_muscles": e["primary_muscles"], "secondary_muscles": e["secondary_muscles"],
            "level": None, "mechanic": None, "force": None, "instructions": e["instructions"],
            "aliases": e["aliases"], "merged_from": [], "demo": demo, "_media": [],
        })
    return out


def apply_aliases(exercises: list[dict], path: Path = ALIASES_JSON) -> int:
    """Attach common gym names from scripts/exercise_aliases.json; returns how many were added."""
    by_id = {r["id"]: r for r in exercises}
    added = 0
    for entry in json.loads(path.read_text()):
        r = by_id.get(entry["id"])
        assert r, f"alias target {entry['id']} ({entry['name']}) not in the library"
        assert r["name"] == entry["name"], f"{entry['id']} is {r['name']!r}, not {entry['name']!r}"
        for alias in entry["aliases"]:
            assert alias.strip() and alias not in r["aliases"], (entry["id"], alias)
            r["aliases"].append(alias)
            added += 1
    return added


def build(downloads: Path, copy_media: bool) -> dict:
    review = Review()
    gv_path, fedb_path = ensure_clone(GV, downloads), ensure_clone(FEDB, downloads)
    exercises, pairs = merge(load_gv(gv_path, review), load_fedb(fedb_path, review))
    for r in exercises:
        r.setdefault("aliases", [])
    extras = load_extras(exercises)
    exercises += extras
    n_aliases = apply_aliases(exercises)
    print(f"curated: {len(extras)} extra exercises, {n_aliases} aliases")
    exercises.sort(key=lambda r: (r["name"].lower(), r["id"]))

    media = [m for r in exercises for m in r.pop("_media")]
    for r in exercises:
        r.pop("_model_variant", None)
    body = json.dumps(exercises, sort_keys=True, ensure_ascii=False)
    doc = {
        "dataset_version": hashlib.sha256(body.encode()).hexdigest()[:12],
        "muscles": list(MUSCLES),
        "attributions": [
            {"source": GV, "title": "exercises-dataset — Hasan Emir Yıldırım",
             "url": "https://github.com/hasaneyldrm/exercises-dataset",
             "revision": revision(gv_path), "license": "MIT (exercise text data)",
             "license_text": gv_license_text(gv_path),
             "media_notice": f"Exercise animations and thumbnails {GYM_VISUAL}. Used at the "
                             "original 180×180 resolution; not covered by the MIT licence."},
            {"source": FEDB, "title": "free-exercise-db — yuhonas",
             "url": "https://github.com/yuhonas/free-exercise-db",
             "revision": revision(fedb_path), "license": "Unlicense (public domain)",
             "license_text": None, "media_notice": None},
        ],
        "exercises": exercises,
    }
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(json.dumps(doc, indent=1, sort_keys=True, ensure_ascii=False) + "\n")

    if copy_media:
        if OUT_MEDIA.exists():
            shutil.rmtree(OUT_MEDIA)
        OUT_MEDIA.mkdir(parents=True)
        for src, dst in media:
            shutil.copyfile(src, OUT_MEDIA / dst)     # byte-for-byte: never resized

    report(doc, pairs, review, len(media) if copy_media else 0)
    return doc


def report(doc: dict, pairs: list, review: Review, n_media: int) -> None:
    ex = doc["exercises"]
    review.print()
    print(f"\n== Merged duplicates ({len(pairs)}), first 15 ==")
    for g, f in pairs[:15]:
        print(f"  {g!r:45} <- {f!r}")
    print("\n== Final counts ==")
    print(f"  exercises: {len(ex)}  (by source: {dict(Counter(r['source'] for r in ex))})")
    print(f"  demo: {dict(Counter((r['demo'] or {}).get('kind', 'none') for r in ex))}")
    print(f"  category: {dict(Counter(r['category'] for r in ex).most_common())}")
    print(f"  equipment: {dict(Counter(r['equipment'] for r in ex).most_common())}")
    print(f"  primary muscle: {dict(Counter(m for r in ex for m in r['primary_muscles']).most_common())}")
    no_muscle = Counter(r["category"] for r in ex if not r["primary_muscles"])
    print(f"  no primary muscle: {dict(no_muscle)}")
    print(f"  media files copied: {n_media}")
    print(f"  dataset_version: {doc['dataset_version']}")
    gif_ok = all(r["demo"]["attribution"] == GYM_VISUAL for r in ex
                 if r["demo"] and r["demo"]["kind"] == "gif")
    print(f"  every GIF record carries the Gym visual attribution: {gif_ok}")
    zercher = [r["name"] for r in ex if "zercher" in r["name"].lower()]
    print(f"  Zercher squat present: {any('squat' in z.lower() for z in zercher)} -> {zercher}")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--downloads", type=Path, default=DOWNLOADS)
    p.add_argument("--no-media", action="store_true", help="write exercises.json only")
    a = p.parse_args()
    build(a.downloads, copy_media=not a.no_media)


if __name__ == "__main__":
    main()
