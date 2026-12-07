"""Tests de l'accordage personnalisé (scordatura) et du rerender."""

import json
from pathlib import Path

import pretty_midi

from auto_sheet.cli import _rerender
from auto_sheet.playback import write_playback_midi
from auto_sheet.tab import assign_string_fret, extract_notes, render_tab

KOYUNBABA = [38, 45, 50, 57, 62, 65]  # D2 A2 D3 A3 D4 F4


def _midi_with(tmp_path: Path, pitches: list[int]) -> Path:
    midi = pretty_midi.PrettyMIDI(initial_tempo=90)
    instrument = pretty_midi.Instrument(program=24)
    for index, pitch in enumerate(pitches):
        start = index * 0.5
        instrument.notes.append(
            pretty_midi.Note(velocity=100, pitch=pitch, start=start, end=start + 0.4)
        )
    midi.instruments.append(instrument)
    path = tmp_path / "transcription.mid"
    midi.write(str(path))
    return path


def test_open_strings_follow_the_tuning():
    # F4 (65) est la corde aiguë à vide dans l'accordage Koyunbaba.
    assert assign_string_fret(65, tuning=KOYUNBABA) == (5, 0)
    # E4 (64) n'existe plus à vide : frette 2 sur la corde de D4.
    assert assign_string_fret(64, tuning=KOYUNBABA) == (4, 2)
    # D2 (38) à vide sur la corde grave.
    assert assign_string_fret(38, tuning=KOYUNBABA) == (0, 0)


def test_extract_notes_with_scordatura(tmp_path: Path):
    midi = _midi_with(tmp_path, [65, 64, 38])
    notes, _ = extract_notes(midi, tuning=KOYUNBABA)
    assert [(n.pitch, n.string, n.fret) for n in notes] == [(65, 5, 0), (64, 4, 2), (38, 0, 0)]


def test_tab_labels_and_header_use_the_tuning(tmp_path: Path):
    midi = _midi_with(tmp_path, [65, 64, 38])
    notes, grid = extract_notes(midi, tuning=KOYUNBABA)
    text = render_tab(notes, grid=grid, tuning=KOYUNBABA)
    assert "accordage D A D A D F" in text
    assert [line[:2] for line in text.splitlines()[1:7]] == ["F|", "D|", "A|", "D|", "A|", "D|"]


def test_playback_uses_scordatura_pitches(tmp_path: Path):
    midi = _midi_with(tmp_path, [65, 64, 38])
    playback = write_playback_midi(midi, tmp_path / "lecture.mid", tuning=KOYUNBABA)
    result = pretty_midi.PrettyMIDI(str(playback))
    assert sorted(note.pitch for note in result.instruments[0].notes) == [38, 64, 65]


def test_rerender_updates_a_generation(tmp_path: Path):
    midi = _midi_with(tmp_path, [65, 64, 38])
    manifest = {
        "source": "test",
        "title": "Koyunbaba",
        "createdAt": "2026-01-01T00:00:00+00:00",
        "files": {
            "audio": "test.wav",
            "midi": "transcription.mid",
            "musicxml": "partition.musicxml",
            "tab": "tablature.tab",
            "svg": None,
            "tabPdf": None,
        },
        "cellMs": 250.0,
        "noteCount": 3,
        "bpm": 60.0,
    }
    (tmp_path / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")

    assert _rerender(tmp_path, KOYUNBABA) == 0
    updated = json.loads((tmp_path / "manifest.json").read_text(encoding="utf-8"))
    assert updated["tuning"] == KOYUNBABA
    assert updated["files"]["playback"] == "lecture.mid"
    assert (tmp_path / "lecture.mid").is_file()
    assert (tmp_path / "tablature.tab").is_file()
    assert "accordage D A D A D F" in (tmp_path / "tablature.tab").read_text(encoding="utf-8")
    assert updated["title"] == "Koyunbaba"
