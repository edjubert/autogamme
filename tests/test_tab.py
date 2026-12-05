"""Tests de l'assignation corde/frette et du rendu de la tablature."""

from pathlib import Path

import pretty_midi

from auto_sheet.tab import (
    MAX_FRET,
    TUNING,
    assign_string_fret,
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


def test_render_tab_from_synthetic_midi(tmp_path: Path):
    midi = pretty_midi.PrettyMIDI()
    instrument = pretty_midi.Instrument(program=24)  # guitare nylon
    instrument.notes.append(pretty_midi.Note(velocity=100, pitch=64, start=0.0, end=0.5))
    instrument.notes.append(pretty_midi.Note(velocity=100, pitch=60, start=0.5, end=1.0))
    midi.instruments.append(instrument)
    midi_path = tmp_path / "test.mid"
    midi.write(str(midi_path))

    notes, cell = extract_notes(midi_path)
    assert [(n.pitch, n.string, n.fret) for n in notes] == [(64, 5, 0), (60, 4, 1)]
    assert cell == 0.5  # écart entre les deux attaques

    text = render_tab(notes, cell)
    assert text.splitlines()[1].startswith("e|")
    assert "0" in text.splitlines()[1]  # mi aigu à vide en premier

    out = write_tab(midi_path, tmp_path / "out.tab")
    assert out.read_text(encoding="utf-8") == text
    assert len(TUNING) == 6
