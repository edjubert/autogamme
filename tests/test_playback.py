"""Tests du MIDI de lecture dérivé de la tablature."""

from pathlib import Path

import pretty_midi

from auto_sheet.playback import write_playback_midi
from auto_sheet.tab import TUNING, TabNote, extract_notes


def _source_midi(tmp_path: Path) -> Path:
    midi = pretty_midi.PrettyMIDI(initial_tempo=96)
    instrument = pretty_midi.Instrument(program=24)
    for pitch, start in [(64, 0.0), (60, 0.5), (64, 1.0)]:
        instrument.notes.append(
            pretty_midi.Note(velocity=100, pitch=pitch, start=start, end=start + 0.4)
        )
    midi.instruments.append(instrument)
    path = tmp_path / "source.mid"
    midi.write(str(path))
    return path


def test_playback_uses_written_tab_pitches(tmp_path: Path):
    source = _source_midi(tmp_path)
    playback = write_playback_midi(source, tmp_path / "lecture.mid")

    notes, grid = extract_notes(source)
    result = pretty_midi.PrettyMIDI(str(playback))
    played = sorted(
        (round(note.start, 3), note.pitch)
        for note in result.instruments[0].notes
    )
    expected = sorted(
        (round(grid.time_for_cell(note.cell), 3), TUNING[note.string] + note.fret)
        for note in notes
    )
    assert played == expected


def test_playback_is_quantized_on_the_grid(tmp_path: Path):
    source = _source_midi(tmp_path)
    playback = write_playback_midi(source, tmp_path / "lecture.mid")
    result = pretty_midi.PrettyMIDI(str(playback))
    _, grid = extract_notes(source)
    for note in result.instruments[0].notes:
        position = note.start / grid.cell_duration
        assert abs(position - round(position)) < 1e-6
    assert result.instruments[0].program == 24


def test_overlapping_same_pitch_notes_are_clipped(tmp_path: Path):
    from auto_sheet.grid import Grid as RhythmGrid
    from auto_sheet.playback import playback_from_notes

    grid = RhythmGrid(beats=None, cell_duration=0.25)
    notes = [
        TabNote(0.0, 40, 0, 0, end=0.40, cell=0),
        TabNote(0.25, 40, 0, 0, end=0.65, cell=1),
    ]
    out = playback_from_notes(notes, grid, TUNING, tmp_path / "clip.mid")
    result = pretty_midi.PrettyMIDI(str(out))
    played = sorted(result.instruments[0].notes, key=lambda note: note.start)
    assert played[0].end <= played[1].start - 0.009
