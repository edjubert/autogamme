"""Conversion du MIDI vers une partition MusicXML (ouvrable dans MuseScore).

On force l'instrument Guitare et la clé de sol 8vb (usage guitare classique),
le vrai titre et le tempo estimé, sinon music21 déduit un instrument par
défaut (ex. Electric Piano) et une clé selon la tessiture.
"""

from __future__ import annotations

from pathlib import Path


def midi_to_musicxml(
    midi_path: Path,
    out_path: Path,
    title: str = "",
    bpm: float | None = None,
) -> Path:
    """Convertit un fichier MIDI en MusicXML, quantifié en doubles croches."""
    from music21 import clef, converter, instrument, metadata, tempo

    score = converter.parse(str(midi_path))
    for part in score.parts:
        for inst in list(part.recurse().getElementsByClass(instrument.Instrument)):
            if inst.activeSite is not None:
                inst.activeSite.remove(inst)
        part.insert(0, instrument.Guitar())
        measures = part.getElementsByClass("Measure")
        if measures:
            first = measures[0]
            for existing in list(first.getElementsByClass(clef.Clef)):
                first.remove(existing)
            first.insert(0, clef.Treble8vbClef())
            if bpm:
                for mark in list(first.getElementsByClass(tempo.MetronomeMark)):
                    first.remove(mark)
                first.insert(0, tempo.MetronomeMark(number=int(round(bpm))))
        else:
            for existing in list(part.recurse().getElementsByClass(clef.Clef)):
                if existing.activeSite is not None:
                    existing.activeSite.remove(existing)
            part.insert(0, clef.Treble8vbClef())
            if bpm:
                part.insert(0, tempo.MetronomeMark(number=int(round(bpm))))
    if title:
        score.metadata = metadata.Metadata(title=title)

    quantize = getattr(score, "quantize", None)
    if callable(quantize):
        try:
            score = quantize(4)
        except Exception:
            pass
    score.write("musicxml", fp=str(out_path))
    return out_path
