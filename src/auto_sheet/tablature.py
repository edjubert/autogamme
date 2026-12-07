"""Document de tablature éditable (tablature.json).

Le document est indépendant du MIDI : il contient l'accordage, la grille
(beats) et une note par corde et par case. C'est lui que l'éditeur de l'app
modifie, puis le mode `--render-tab` régénère la tablature ASCII, le PDF et le
MIDI de lecture.
"""

from __future__ import annotations

import json
from pathlib import Path

from .grid import Grid
from .tab import TabNote, build_cells


def document_from_notes(
    notes: list[TabNote],
    grid: Grid,
    tuning: list[int],
    beats_per_bar: int | None = None,
) -> dict:
    """Construit le document éditable à partir des notes et de la grille.

    On ne garde qu'une note par corde et par case (la plus haute, celle qui est
    affichée), comme dans le rendu.
    """
    kept: dict[tuple[int, int], TabNote] = {}
    for note in notes:
        key = (note.cell, note.string)
        current = kept.get(key)
        if current is None or note.fret > current.fret:
            kept[key] = note
    ordered = sorted(kept.values(), key=lambda n: (n.cell, n.string))
    return {
        "tuning": list(tuning),
        "beatsPerBar": beats_per_bar,
        "cellMs": round(60000.0 / (grid.tempo_bpm() * 4), 1),
        "beats": grid.beats,
        "notes": [
            {
                "cell": note.cell,
                "string": note.string,
                "fret": note.fret,
                "harmonic": note.harmonic,
            }
            for note in ordered
        ],
    }


def notes_from_document(document: dict, grid: Grid | None = None) -> tuple[list[TabNote], Grid, list[int]]:
    """Reconstruit les notes, la grille et l'accordage depuis un document."""
    tuning = [int(value) for value in document.get("tuning") or []]
    if len(tuning) != 6:
        raise ValueError("tablature.json : accordage à 6 cordes attendu")
    beats = document.get("beats")
    cell_ms = document.get("cellMs")
    grid = grid or Grid(
        beats=[float(value) for value in beats] if beats else None,
        cell_duration=(float(cell_ms) / 1000.0) if cell_ms else 0.25,
    )
    notes: list[TabNote] = []
    for entry in document.get("notes") or []:
        cell = int(entry["cell"])
        string = int(entry["string"])
        fret = int(entry["fret"])
        start, end = grid.cell_span(cell)
        notes.append(
            TabNote(
                start=start,
                pitch=tuning[string] + fret,
                string=string,
                fret=fret,
                end=end,
                cell=cell,
                harmonic=bool(entry.get("harmonic")),
            )
        )
    notes.sort(key=lambda note: (note.cell, -note.pitch))
    return notes, grid, tuning


def write_document(path: Path, document: dict) -> Path:
    path.write_text(json.dumps(document, indent=2, ensure_ascii=False), encoding="utf-8")
    return path


def read_document(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def cell_count(notes: list[TabNote]) -> int:
    """Nombre de cases couvertes (pour borner le curseur de l'app)."""
    cells = build_cells(notes)
    return (max(cells) + 1) if cells else 0
