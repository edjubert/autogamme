"""Tests du document de tablature éditable et du mode --render-tab."""

import json
from pathlib import Path

from auto_sheet.cli import _render_tab
from auto_sheet.grid import Grid
from auto_sheet.tab import TabNote
from auto_sheet.tablature import (
    document_from_notes,
    notes_from_document,
    read_document,
    write_document,
)

KOYUNBABA = [38, 45, 50, 57, 62, 65]


def test_document_roundtrip(tmp_path: Path):
    grid = Grid(beats=[0.0, 0.5, 1.0, 1.5])
    notes = [
        TabNote(0.0, 38, 0, 0, cell=0),
        TabNote(0.5, 62, 4, 0, cell=2),
        TabNote(1.0, 65, 5, 0, cell=4, harmonic=True),
    ]
    document = document_from_notes(notes, grid, KOYUNBABA, beats_per_bar=3)
    path = write_document(tmp_path / "tablature.json", document)
    restored = read_document(path)
    notes2, grid2, tuning = notes_from_document(restored)
    assert tuning == KOYUNBABA
    assert restored["beatsPerBar"] == 3
    assert [(n.cell, n.string, n.fret) for n in notes2] == [(0, 0, 0), (2, 4, 0), (4, 5, 0)]
    assert notes2[-1].harmonic is True
    assert grid2.time_for_cell(2) == grid.time_for_cell(2)


def test_render_tab_regenerates_outputs(tmp_path: Path):
    grid = Grid(beats=[0.0, 0.5, 1.0, 1.5])
    notes = [TabNote(0.0, 38, 0, 0, cell=0, end=0.3)]
    document = document_from_notes(notes, grid, KOYUNBABA, beats_per_bar=4)
    (tmp_path / "tablature.json").write_text(
        json.dumps(document), encoding="utf-8"
    )
    manifest = {
        "source": "test",
        "title": "Test",
        "createdAt": "2026-01-01T00:00:00+00:00",
        "files": {"audio": None, "midi": "transcription.mid", "tab": "tablature.tab"},
        "cellMs": 125.0,
        "noteCount": 1,
        "bpm": 120.0,
    }
    (tmp_path / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")

    assert _render_tab(tmp_path) == 0
    updated = json.loads((tmp_path / "manifest.json").read_text(encoding="utf-8"))
    assert updated["files"]["tabJson"] == "tablature.json"
    assert (tmp_path / "tablature.tab").is_file()
    assert (tmp_path / "lecture.mid").is_file()
    text = (tmp_path / "tablature.tab").read_text(encoding="utf-8")
    assert "accordage D A D A D F" in text
