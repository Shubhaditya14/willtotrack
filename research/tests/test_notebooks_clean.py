"""Notebooks show real health data: committed copies must have no outputs."""

import json
from pathlib import Path

NOTEBOOKS = Path(__file__).resolve().parents[1] / "notebooks"


def test_committed_notebooks_have_no_outputs():
    for nb_path in NOTEBOOKS.glob("*.ipynb"):
        nb = json.loads(nb_path.read_text())
        dirty = [i for i, c in enumerate(nb["cells"]) if c.get("outputs") or c.get("execution_count")]
        assert not dirty, f"{nb_path.name}: clear outputs before committing (cells {dirty})"
