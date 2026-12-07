"""MIDI de lecture dérivé de la partition écrite (cordes/frettes + accordage).

Contrairement à transcription.mid (sortie brute du modèle audio), ce fichier
reproduit exactement la tablature affichée : chaque note est replacée sur la
grille (celle des beats détectés), et sa hauteur vaut hauteur de corde à vide
plus frette.
"""

from __future__ import annotations

from pathlib import Path

import pretty_midi

from .grid import Grid
from .tab import TUNING, TabNote, extract_notes

GUITAR_PROGRAM = 24  # guitare classique (nylon), programme General MIDI
VELOCITY = 80


def write_playback_midi(
    midi_path: Path,
    out_path: Path,
    tuning: list[int] = TUNING,
    grid: Grid | None = None,
) -> Path:
    """Écrit un MIDI de lecture fidèle à la tablature, à partir d'un MIDI source."""
    notes, grid = extract_notes(midi_path, tuning=tuning, grid=grid)
    return playback_from_notes(notes, grid, tuning, out_path)


def playback_from_notes(
    notes: list[TabNote],
    grid: Grid,
    tuning: list[int],
    out_path: Path,
) -> Path:
    """Écrit le MIDI de lecture correspondant à une liste de notes de tablature."""
    playback = pretty_midi.PrettyMIDI(initial_tempo=grid.tempo_bpm())
    guitar = pretty_midi.Instrument(program=GUITAR_PROGRAM, name="guitare")
    for note in notes:
        pitch = tuning[note.string] + note.fret
        start, cell_end = grid.cell_span(note.cell)
        end = max(note.end, start + (cell_end - start) * 0.6)
        guitar.notes.append(
            pretty_midi.Note(velocity=VELOCITY, pitch=pitch, start=start, end=end)
        )
    playback.instruments.append(guitar)
    playback.write(str(out_path))
    return out_path
