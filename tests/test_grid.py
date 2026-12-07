"""Tests de la grille temporelle (uniforme et carte de beats)."""

from auto_sheet.grid import Grid


def test_uniform_grid_roundtrip():
    grid = Grid(beats=None, cell_duration=0.125)
    assert grid.uniform
    assert grid.cell_for_time(0.3) == round(0.3 / 0.125)
    assert grid.time_for_cell(2) == 0.25
    assert grid.tempo_bpm() == 120


def test_beat_map_roundtrip():
    grid = Grid(beats=[0.0, 0.5, 1.1, 1.5])
    assert not grid.uniform
    assert grid.cell_for_time(0.0) == 0
    assert grid.cell_for_time(0.25) == 2  # milieu du premier beat
    assert grid.cell_for_time(1.1) == 8  # début du troisième beat
    assert grid.time_for_cell(2) == 0.25
    assert abs(grid.time_for_cell(6) - 0.8) < 1e-9  # milieu du beat 0.5-1.1


def test_beat_map_extrapolates_before_and_after():
    grid = Grid(beats=[1.0, 1.5, 2.0])
    assert grid.cell_for_time(0.75) == -2
    assert grid.time_for_cell(-2) == 0.75
    assert grid.cell_for_time(2.25) == 10
    assert abs(grid.time_for_cell(10) - 2.25) < 1e-9


def test_local_tempo_follows_beats():
    grid = Grid(beats=[0.0, 0.5, 1.0, 1.4])
    assert abs(grid.tempo_bpm(0) - 120) < 1e-6
    assert abs(grid.tempo_bpm(12) - 150) < 1e-6


def test_notes_before_first_beat_land_in_cell_zero():
    import pretty_midi

    from auto_sheet.tab import extract_notes

    grid = Grid(beats=[1.0, 1.5, 2.0])
    midi = pretty_midi.PrettyMIDI()
    instrument = pretty_midi.Instrument(program=24)
    instrument.notes.append(pretty_midi.Note(100, 40, 0.2, 0.6))
    midi.instruments.append(instrument)
    import tempfile
    from pathlib import Path

    with tempfile.TemporaryDirectory() as temporary:
        path = Path(temporary) / "test.mid"
        midi.write(str(path))
        notes, _ = extract_notes(path, grid=grid)
    assert notes[0].cell == 0
