"""Committed golden vectors must match what the current Python code produces."""

from willtotrack_research.fixtures import FIXTURES_DIR, build_all, render


def test_fixtures_up_to_date():
    for name, doc in build_all().items():
        path = FIXTURES_DIR / f"{name}.json"
        assert path.exists(), f"missing {path.name}: run `uv run write-fixtures`"
        assert path.read_text() == render(doc), f"{path.name} is stale: run `uv run write-fixtures`"


def test_fixtures_are_synthetic():
    assert all(doc["synthetic"] for doc in build_all().values())
