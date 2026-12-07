from __future__ import annotations

from collections.abc import Collection
from dataclasses import dataclass
from pathlib import Path

import pretty_midi

from .grid import CELLS_PER_BEAT, Grid

# Accordage standard, de la corde la plus grave (Mi2) à la plus aiguë (Mi4).
TUNING = [40, 45, 50, 55, 59, 64]
STRING_NAMES = ["E", "A", "D", "G", "B", "e"]  # même ordre que TUNING
MAX_FRET = 24

NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

CELLS_PER_LINE = 48
BIN_SECONDS = 0.01  # résolution de l'histogramme d'attaques
MIN_BEAT = 0.2  # 300 BPM max
MAX_BEAT = 1.0  # 60 BPM min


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
    cell: int = 0
    harmonic: bool = False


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


def compute_cell_duration(onsets: list[float]) -> float:
    """Estime la pulsation par autocorrélation des attaques, puis la case.

    Une case vaut un quart de pulsation (double croche). Retourne 0.25 s si
    le morceau a moins de 4 attaques. Sert de repli quand l'audio n'est pas
    disponible pour un beat tracking.
    """
    distinct = sorted(set(round(t, 3) for t in onsets))
    if len(distinct) < 4:
        return 0.25
    size = int(distinct[-1] / BIN_SECONDS) + 1
    hist = [0] * size
    for t in distinct:
        hist[int(t / BIN_SECONDS)] += 1
    lags = range(int(MIN_BEAT / BIN_SECONDS), int(MAX_BEAT / BIN_SECONDS) + 1)
    scores = {lag: sum(hist[i] * hist[i + lag] for i in range(size - lag)) for lag in lags}
    best = max(scores.values())
    beat = min(lag for lag, score in scores.items() if score >= 0.9 * best) * BIN_SECONDS
    return beat / CELLS_PER_BEAT


def extract_notes(
    midi_path: Path,
    tuning: list[int] = TUNING,
    grid: Grid | None = None,
) -> tuple[list[TabNote], Grid]:
    """Extrait les notes du MIDI et leur assigne corde, frette et case.

    Si une grille est fournie (ex. beats détectés dans l'audio), elle sert à
    placer les notes ; sinon on retombe sur une grille uniforme déduite des
    attaques du MIDI.
    Retourne (notes, grille).
    """
    midi = pretty_midi.PrettyMIDI(str(midi_path))
    raw = [note for inst in midi.instruments if not inst.is_drum for note in inst.notes]
    grid = grid or Grid(beats=None, cell_duration=compute_cell_duration([n.start for n in raw]))
    by_cell: dict[int, dict[int, tuple[float, float]]] = {}
    for note in raw:
        # Les notes avant le premier beat sont ramenées en case 0.
        cell = max(0, grid.cell_for_time(note.start))
        pitches = by_cell.setdefault(cell, {})
        existing = pitches.get(note.pitch)
        pitches[note.pitch] = (
            (min(note.start, existing[0]), max(note.end, existing[1]))
            if existing
            else (note.start, note.end)
        )
    notes: list[TabNote] = []
    for cell in sorted(by_cell):
        used_strings: set[int] = set()
        # Les notes les plus aiguës occupent d'abord les cordes qu'elles peuvent atteindre.
        for pitch in sorted(by_cell[cell], reverse=True):
            start, end = by_cell[cell][pitch]
            placed = assign_string_fret(pitch, used_strings=used_strings, tuning=tuning)
            if placed is not None:
                string, fret = placed
                used_strings.add(string)
                notes.append(
                    TabNote(
                        start=start,
                        pitch=pitch,
                        string=string,
                        fret=fret,
                        end=end,
                        cell=cell,
                    )
                )
    notes.sort(key=lambda note: (note.cell, -note.pitch))
    return notes, grid


def build_cells(notes: list[TabNote]) -> dict[int, list[TabNote]]:
    """Regroupe les notes par case de la grille."""
    cells: dict[int, list[TabNote]] = {}
    for note in notes:
        cells.setdefault(note.cell, []).append(note)
    return cells


def render_tab(
    notes: list[TabNote],
    grid: Grid | None = None,
    tuning: list[int] = TUNING,
    beats_per_bar: int | None = None,
) -> str:
    """Rend les notes en tablature ASCII, une case par double croche."""
    if not notes:
        return "Aucune note détectée.\n"
    cells = build_cells(notes)
    max_cell = max(cells)
    # Une case de 4 caractères quand des harmoniques sont présentes (◇N).
    width = 4 if any(note.harmonic for note in notes) else 3
    names = tuning_names(tuning)
    detail = "une case = double croche"
    if grid is not None:
        detail = f"tempo médian ~{grid.tempo_bpm():.0f} BPM, {detail}"
    if beats_per_bar:
        detail = f"mesure {beats_per_bar}/4 estimée, {detail}"
    lines = [f"# accordage {' '.join(names)}, {detail}"]
    for start in range(0, max_cell + 1, CELLS_PER_LINE):
        if start:
            lines.append("")
        for string in reversed(range(len(tuning))):
            row = []
            for cell in range(start, min(start + CELLS_PER_LINE, max_cell + 1)):
                on_string = [note for note in cells.get(cell, []) if note.string == string]
                if on_string:
                    note = max(on_string, key=lambda n: n.fret)
                    label = f"◇{note.fret}" if note.harmonic else str(note.fret)
                    row.append(label.rjust(width - 1) + "-")
                else:
                    row.append("-" * width)
            lines.append(names[string] + "|" + "".join(row))
    return "\n".join(lines) + "\n"


def write_tab(
    midi_path: Path,
    out_path: Path,
    tuning: list[int] = TUNING,
    grid: Grid | None = None,
) -> Path:
    """Écrit la tablature ASCII du MIDI dans out_path."""
    notes, grid = extract_notes(midi_path, tuning=tuning, grid=grid)
    out_path.write_text(render_tab(notes, grid=grid, tuning=tuning), encoding="utf-8")
    return out_path
