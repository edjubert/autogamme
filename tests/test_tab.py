"""Tests de l'assignation corde/frette et du rendu de la tablature."""

from pathlib import Path

import pretty_midi

from auto_sheet.tab import (
    CELLS_PER_LINE,
    MAX_FRET,
    TUNING,
    TabNote,
    assign_string_fret,
    compute_cell_duration,
    extract_notes,
    render_tab,
    write_tab,
)


def test_open_strings():
    assert assign_string_fret(64) == (5, 0)  # Mi4 = corde de mi aigu à vide
    assert assign_string_fret(40) == (0, 0)  # Mi2 = corde grave à vide


def test_lowest_fret_wins():
    # Do4 (60) : fret 5 sur la corde de Sol, fret 1 sur la corde de Si
    assert assign_string_fret(60) == (4, 1)


def test_prefers_string_close_to_previous():
    # Fa4 (65) : fret 1 corde de mi aigu (5) ou fret 6 corde de Si (4)
    assert assign_string_fret(65, prev_string=5) == (5, 1)


def test_out_of_range_returns_none():
    assert assign_string_fret(30) is None
    assert assign_string_fret(TUNING[-1] + MAX_FRET + 1) is None  # au-delà de la 24e frette


def test_cell_duration_from_onset_autocorrelation():
    # attaques toutes les 0.25 s : pulsation à 0.25 s, une case = 0.0625 s
    onsets = [i * 0.25 for i in range(8)]
    assert compute_cell_duration(onsets) == 0.0625
    # attaques toutes les 0.5 s : une case = 0.125 s
    assert compute_cell_duration([i * 0.5 for i in range(6)]) == 0.125
    # moins de 4 attaques : valeur par défaut
    assert compute_cell_duration([0.0, 0.5]) == 0.25


def test_render_tab_from_synthetic_midi(tmp_path: Path):
    midi = pretty_midi.PrettyMIDI()
    instrument = pretty_midi.Instrument(program=24)  # guitare nylon
    instrument.notes.append(pretty_midi.Note(velocity=100, pitch=64, start=0.0, end=0.5))
    instrument.notes.append(pretty_midi.Note(velocity=100, pitch=60, start=0.5, end=1.0))
    midi.instruments.append(instrument)
    midi_path = tmp_path / "test.mid"
    midi.write(str(midi_path))

    notes, grid = extract_notes(midi_path)
    assert [(n.pitch, n.string, n.fret) for n in notes] == [(64, 5, 0), (60, 4, 1)]
    assert grid.uniform and grid.cell_duration == 0.25  # moins de 4 attaques

    text = render_tab(notes, grid=grid)
    assert text.splitlines()[1].startswith("e|")
    assert "0" in text.splitlines()[1]  # mi aigu à vide en premier

    out = write_tab(midi_path, tmp_path / "out.tab")
    assert out.read_text(encoding="utf-8") == text
    assert len(TUNING) == 6


def test_chord_uses_distinct_strings_without_inventing_a_tempo(tmp_path: Path):
    midi = pretty_midi.PrettyMIDI()
    guitar = pretty_midi.Instrument(program=24)
    for pitch in (64, 65, 67, 71):
        guitar.notes.append(pretty_midi.Note(100, pitch, 0.0, 0.5))
    midi.instruments.append(guitar)
    midi_path = tmp_path / "accord.mid"
    midi.write(str(midi_path))

    notes, grid = extract_notes(midi_path)
    assert [(note.pitch, note.string, note.fret) for note in notes] == [
        (71, 5, 7), (67, 4, 8), (65, 3, 10), (64, 2, 14),
    ]
    assert grid.uniform and grid.cell_duration == 0.25


def test_long_tab_repeats_the_six_strings_at_each_line_break():
    notes = [TabNote(0.0, 52, 0, 12, cell=CELLS_PER_LINE)]
    lines = render_tab(notes).splitlines()
    assert [line[:2] for line in lines[1:7]] == ["e|", "B|", "G|", "D|", "A|", "E|"]
    assert lines[7] == ""
    assert lines[8:14] == ["e|---", "B|---", "G|---", "D|---", "A|---", "E|12-"]
