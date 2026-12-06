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


CELLS_PER_LINE = 48
BIN_SECONDS = 0.01  # résolution de l'histogramme d'attaques
MIN_BEAT = 0.2  # 300 BPM max
MAX_BEAT = 1.0  # 60 BPM min


def compute_cell_duration(onsets: list[float]) -> float:
    """Estime la pulsation par autocorrélation des attaques, puis la case.

    Une case vaut un quart de pulsation (double croche). Retourne 0.25 s si
    le morceau a moins de 4 attaques.
    """
    if len(onsets) < 4:
        return 0.25
    size = int(max(onsets) / BIN_SECONDS) + 1
    hist = [0] * size
    for t in onsets:
        hist[int(t / BIN_SECONDS)] += 1
    lags = range(int(MIN_BEAT / BIN_SECONDS), int(MAX_BEAT / BIN_SECONDS) + 1)
    scores = {lag: sum(hist[i] * hist[i + lag] for i in range(size - lag)) for lag in lags}
    best = max(scores.values())
    beat = min(lag for lag, score in scores.items() if score >= 0.9 * best) * BIN_SECONDS
    return beat / 4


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


def build_cells(notes: list[TabNote], cell_duration: float) -> dict[int, list[TabNote]]:
    """Regroupe les notes par case de la grille (index = round(start / cell))."""
    cells: dict[int, list[TabNote]] = {}
    for note in notes:
        cells.setdefault(round(note.start / cell_duration), []).append(note)
    return cells


def render_tab(notes: list[TabNote], cell_duration: float) -> str:
    """Rend les notes en tablature ASCII, sur une grille régulière."""
    if not notes:
        return "Aucune note détectée.\n"
    cells = build_cells(notes, cell_duration)
    max_cell = max(cells)
    width = 3
    tempo_estime = 60.0 / (cell_duration * 4)
    lines = [
        f"# accordage standard, une case = {cell_duration * 1000:.0f} ms "
        f"(tempo estimé ~{tempo_estime:.0f} BPM, une case = double croche)"
    ]
    for string in reversed(range(len(TUNING))):
        row = []
        for cell in range(max_cell + 1):
            frets = cells.get(cell, [])
            on_string = [n for n in frets if n.string == string]
            if on_string:
                row.append(str(max(n.fret for n in on_string)).ljust(width - 1) + "-")
            else:
                row.append("-" * width)
        for i in range(0, len(row), CELLS_PER_LINE):
            chunk = "".join(row[i : i + CELLS_PER_LINE])
            prefix = STRING_NAMES[string] + "|" if i == 0 else " |"
            lines.append(prefix + chunk)
    return "\n".join(lines) + "\n"


def write_tab(midi_path: Path, out_path: Path) -> Path:
    """Écrit la tablature ASCII du MIDI dans out_path."""
    notes, cell_duration = extract_notes(midi_path)
    out_path.write_text(render_tab(notes, cell_duration), encoding="utf-8")
    return out_path
