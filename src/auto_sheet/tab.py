"""Génération d'une tablature ASCII depuis un MIDI, en accordage standard guitare."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import pretty_midi

# Accordage standard, de la corde la plus grave (Mi2) à la plus aiguë (Mi4).
TUNING = [40, 45, 50, 55, 59, 64]
STRING_NAMES = ["E", "A", "D", "G", "B", "e"]  # même ordre que TUNING
MAX_FRET = 24


@dataclass
class TabNote:
    start: float
    pitch: int
    string: int  # index dans TUNING, 0 = Mi grave
    fret: int


def assign_string_fret(pitch: int, prev_string: int | None = None) -> tuple[int, int] | None:
    """Choisit (corde, frette) pour une hauteur MIDI.

    On prend la frette la plus basse possible. En cas d'égalité, on préfère la
    corde la plus proche de la corde précédente pour limiter les sauts.
    Retourne None si la note est hors de la tessiture de la guitare.
    """
    candidates = [
        (string, pitch - open_pitch)
        for string, open_pitch in enumerate(TUNING)
        if 0 <= pitch - open_pitch <= MAX_FRET
    ]
    if not candidates:
        return None
    if prev_string is None:
        return min(candidates, key=lambda c: c[1])
    return min(candidates, key=lambda c: (c[1], abs(c[0] - prev_string)))


def compute_cell_duration(onsets: list[float]) -> float:
    """Déduit la durée d'une case de tablature des écarts entre attaques.

    On prend le plus petit écart significatif entre deux attaques distinctes,
    borné entre 40 ms et 1 s. C'est plus fiable que l'estimation de tempo sur
    un MIDI clairsemé.
    """
    distinct = sorted(set(round(t, 3) for t in onsets))
    diffs = [b - a for a, b in zip(distinct, distinct[1:]) if b - a > 0.02]
    if not diffs:
        return 0.25
    return max(0.04, min(1.0, min(diffs)))


def extract_notes(midi_path: Path) -> tuple[list[TabNote], float]:
    """Extrait les notes du MIDI et leur assigne corde et frette.

    Retourne (notes, durée d'une case de tablature en secondes).
    """
    midi = pretty_midi.PrettyMIDI(str(midi_path))
    raw = sorted(
        (note for instrument in midi.instruments for note in instrument.notes),
        key=lambda n: (n.start, n.pitch),
    )
    cell_duration = compute_cell_duration([n.start for n in raw])
    notes: list[TabNote] = []
    prev_string: int | None = None
    for note in raw:
        placed = assign_string_fret(note.pitch, prev_string)
        if placed is None:
            continue
        string, fret = placed
        notes.append(TabNote(start=note.start, pitch=note.pitch, string=string, fret=fret))
        prev_string = string
    return notes, cell_duration


def render_tab(notes: list[TabNote], cell_duration: float) -> str:
    """Rend les notes en tablature ASCII, sur une grille régulière."""
    if not notes:
        return "Aucune note détectée.\n"
    cells: dict[int, list[TabNote]] = {}
    for note in notes:
        cells.setdefault(round(note.start / cell_duration), []).append(note)
    max_cell = max(cells)
    width = 3
    lines = [f"# accordage standard, une case = {cell_duration * 1000:.0f} ms"]
    for string in reversed(range(len(TUNING))):
        row = [STRING_NAMES[string] + "|"]
        for cell in range(max_cell + 1):
            frets = cells.get(cell, [])
            on_string = [n for n in frets if n.string == string]
            if on_string:
                row.append(str(max(n.fret for n in on_string)).ljust(width - 1) + "-")
            else:
                row.append("-" * width)
        lines.append("".join(row))
    return "\n".join(lines) + "\n"


def write_tab(midi_path: Path, out_path: Path) -> Path:
    """Écrit la tablature ASCII du MIDI dans out_path."""
    notes, cell_duration = extract_notes(midi_path)
    out_path.write_text(render_tab(notes, cell_duration), encoding="utf-8")
    return out_path
