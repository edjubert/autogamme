"""Conversion du MIDI vers une partition MusicXML (ouvrable dans MuseScore)."""

from __future__ import annotations

from pathlib import Path


def midi_to_musicxml(midi_path: Path, out_path: Path) -> Path:
    """Convertit un fichier MIDI en MusicXML, avec quantification en doubles croches."""
    from music21 import converter

    score = converter.parse(str(midi_path))
    quantize = getattr(score, "quantize", None)
    if callable(quantize):
        try:
            score = quantize(4)
        except Exception:
            pass
    score.write("musicxml", fp=str(out_path))
    return out_path
