from pathlib import Path
from xml.etree import ElementTree

import pretty_midi
import pytest
from music21 import converter, tempo

from auto_sheet.render import musicxml_to_svg
from auto_sheet.score import midi_to_musicxml


def test_score_uses_the_estimated_tempo_for_the_note_grid(tmp_path: Path):
    midi = pretty_midi.PrettyMIDI(initial_tempo=120)
    instrument = pretty_midi.Instrument(program=0)
    instrument.notes.append(pretty_midi.Note(100, 64, 0.0, 0.75))
    instrument.notes.append(pretty_midi.Note(100, 65, 0.75, 1.5))
    midi.instruments.append(instrument)
    midi_path = tmp_path / "score.mid"
    midi.write(str(midi_path))

    path = midi_to_musicxml(midi_path, tmp_path / "partition.musicxml", bpm=80)
    score = converter.parse(path, forceSource=True)
    assert [note.getOffsetInHierarchy(score) for note in score.recurse().notes] == [0, 1]
    assert score.recurse().getElementsByClass(tempo.MetronomeMark).first().number == 80
    xml = ElementTree.parse(path)
    assert xml.findtext(".//clef/clef-octave-change") == "-1"
    assert xml.findtext(".//midi-program") == "25"


def test_svg_keeps_notes_from_all_pages(tmp_path: Path):
    pytest.importorskip("verovio")
    measures = "".join(
        f'<measure number="{index}"><note><pitch><step>A</step><octave>4</octave>'
        '</pitch><duration>4</duration><type>whole</type></note></measure>'
        for index in range(2, 321)
    )
    musicxml = tmp_path / "partition.musicxml"
    musicxml.write_text(
        '<score-partwise version="4.0"><part-list><score-part id="P1"><part-name>Guitar</part-name>'
        '</score-part></part-list><part id="P1"><measure number="1">'
        '<attributes><divisions>1</divisions></attributes><note><pitch><step>A</step><octave>4</octave>'
        '</pitch><duration>4</duration><type>whole</type></note></measure>' + measures + '</part></score-partwise>',
        encoding="utf-8",
    )
    path = musicxml_to_svg(musicxml, tmp_path / "partition.svg")
    svg = ElementTree.parse(path).getroot()
    notes = [element for element in svg.iter() if element.get("class") == "note"]
    ids = [element.attrib["id"] for element in svg.iter() if "id" in element.attrib]
    assert len(notes) == 320
    assert len(set(ids)) == len(ids)
    assert len(svg.findall("{http://www.w3.org/2000/svg}svg[@y]")) > 1
