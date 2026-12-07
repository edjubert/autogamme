"""Génération d'une tablature ASCII depuis un MIDI, en accordage standard guitare."""

from __future__ import annotations

from collections.abc import Collection
from dataclasses import dataclass
from pathlib import Path

import pretty_midi

# Accordage standard, de la corde la plus grave (Mi2) à la plus aiguë (Mi4).
TUNING = [40, 45, 50, 55, 59, 64]
STRING_NAMES = ["E", "A", "D", "G", "B", "e"]  # même ordre que TUNING
MAX_FRET = 24

NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]


def pitch_name(pitch: int) -> str:
    """Nom de note (sans octave) d'une hauteur MIDI, ex. 65 -> 'F'."""
    return NOTE_NAMES[pitch % 12]


def tuning_names(tuning: list[int]) -> list[str]:
    """Noms des cordes, de la plus grave à la plus aiguë.

    La corde aiguë s'écrit en minuscule quand c'est un mi ('e'), convention
    des tablatures ASCII.
    """
    names = [pitch_name(pitch) for pitch in tuning]
    if names and names[-1] == "E":
        names[-1] = "e"
    return names


@dataclass
class TabNote:
    start: float
    pitch: int
    string: int  # index dans TUNING, 0 = Mi grave
    fret: int
    end: float = 0.0


def assign_string_fret(
    pitch: int,
    prev_string: int | None = None,
    *,
    used_strings: Collection[int] = (),
    tuning: list[int] = TUNING,
) -> tuple[int, int] | None:
    """Choisit (corde, frette) pour une hauteur MIDI.

    On prend la frette la plus basse possible. En cas d'égalité, on préfère la
    corde la plus proche de la corde précédente pour limiter les sauts.
    Retourne None si la note est hors de la tessiture de la guitare.
    """
    candidates = [
        (string, pitch - open_pitch)
        for string, open_pitch in enumerate(tuning)
        if string not in used_strings and 0 <= pitch - open_pitch <= MAX_FRET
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

    Une case vaut un quart de pulsation (double croche). Retourne 0.25 s
    sans attaques distinctes suffisamment nombreuses ou périodiques.
    """
    bins = {round(t / BIN_SECONDS) for t in onsets}
    if len(bins) < 4:
        return 0.25
    lags = range(round(MIN_BEAT / BIN_SECONDS), round(MAX_BEAT / BIN_SECONDS) + 1)
    scores = {lag: sum(onset + lag in bins for onset in bins) for lag in lags}
    best = max(scores.values())
    if best == 0:
        return 0.25
    beat = min(lag for lag, score in scores.items() if score >= 0.9 * best) * BIN_SECONDS
    return beat / 4


def extract_notes(
    midi_path: Path,
    tuning: list[int] = TUNING,
    cell_duration: float | None = None,
) -> tuple[list[TabNote], float]:
    """Extrait les notes du MIDI et leur assigne corde et frette.

    Si cell_duration est fourni (ex. estimé depuis l'audio), il sert de grille,
    sinon la durée de case est déduite des attaques du MIDI.
    Retourne (notes, durée d'une case de tablature en secondes).
    """
    midi = pretty_midi.PrettyMIDI(str(midi_path))
    raw = [note for inst in midi.instruments if not inst.is_drum for note in inst.notes]
    cell = cell_duration or compute_cell_duration([note.start for note in raw])
    by_cell: dict[int, dict[int, tuple[float, float]]] = {}
    for note in raw:
        pitches = by_cell.setdefault(round(note.start / cell), {})
        existing = pitches.get(note.pitch)
        pitches[note.pitch] = (
            (min(note.start, existing[0]), max(note.end, existing[1]))
            if existing
            else (note.start, note.end)
        )
    notes: list[TabNote] = []
    for pitches in by_cell.values():
        used_strings: set[int] = set()
        # Les notes les plus aiguës occupent d'abord les cordes qu'elles peuvent atteindre.
        for pitch in sorted(pitches, reverse=True):
            start, end = pitches[pitch]
            placed = assign_string_fret(pitch, used_strings=used_strings, tuning=tuning)
            if placed is not None:
                string, fret = placed
                used_strings.add(string)
                notes.append(TabNote(start=start, pitch=pitch, string=string, fret=fret, end=end))
    notes.sort(key=lambda note: (note.start, note.pitch))
    return notes, cell


def build_cells(notes: list[TabNote], cell_duration: float) -> dict[int, list[TabNote]]:
    """Regroupe les notes par case de la grille (index = round(start / cell))."""
    cells: dict[int, list[TabNote]] = {}
    for note in notes:
        cells.setdefault(round(note.start / cell_duration), []).append(note)
    return cells


def render_tab(
    notes: list[TabNote], cell_duration: float, tuning: list[int] = TUNING
) -> str:
    """Rend les notes en tablature ASCII, sur une grille régulière."""
    if not notes:
        return "Aucune note détectée.\n"
    cells = build_cells(notes, cell_duration)
    max_cell = max(cells)
    width = 3
    tempo_estime = 60.0 / (cell_duration * 4)
    names = tuning_names(tuning)
    lignes_accordage = " ".join(names)
    lines = [
        f"# accordage {lignes_accordage}, une case = {cell_duration * 1000:.0f} ms "
        f"(tempo estimé ~{tempo_estime:.0f} BPM, une case = double croche)"
    ]
    for start in range(0, max_cell + 1, CELLS_PER_LINE):
        if start:
            lines.append("")
        for string in reversed(range(len(tuning))):
            row = []
            for cell in range(start, min(start + CELLS_PER_LINE, max_cell + 1)):
                frets = [note.fret for note in cells.get(cell, []) if note.string == string]
                row.append(str(max(frets)).ljust(width - 1) + "-" if frets else "-" * width)
            lines.append(names[string] + "|" + "".join(row))
    return "\n".join(lines) + "\n"


def write_tab(midi_path: Path, out_path: Path, tuning: list[int] = TUNING) -> Path:
    """Écrit la tablature ASCII du MIDI dans out_path."""
    notes, cell_duration = extract_notes(midi_path, tuning=tuning)
    out_path.write_text(render_tab(notes, cell_duration, tuning=tuning), encoding="utf-8")
    return out_path
