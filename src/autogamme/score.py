"""Conversion du MIDI vers une partition MusicXML (ouvrable dans MuseScore).

On force l'instrument Guitare et la clé de sol 8vb (usage guitare classique),
le vrai titre et le tempo estimé, sinon music21 déduit un instrument par
défaut (ex. Electric Piano) et une clé selon la tessiture.
"""

from __future__ import annotations

from io import BytesIO
from pathlib import Path

import pretty_midi

from .tab import pitch_name


def midi_to_musicxml(
    midi_path: Path,
    out_path: Path,
    title: str = "",
    bpm: float | None = None,
    tuning: list[int] | None = None,
    beats_per_bar: int | None = None,
) -> Path:
    """Convertit un fichier MIDI en MusicXML, quantifié en doubles croches.

    Avec un accordage non standard, l'instrument est libellé avec les cordes
    (scordatura) pour que la partition indique l'accordage utilisé.
    """
    from music21 import clef, converter, instrument, metadata, meter, note, stream, tempo

    if bpm is None:
        score = converter.parse(midi_path, forceSource=True, quarterLengthDivisors=(4,))
    else:
        # Les notes PrettyMIDI sont en secondes. Recréer la grille à ce tempo
        # avant l'import préserve leur synchronisation avec l'audio.
        original = pretty_midi.PrettyMIDI(str(midi_path))
        timed = pretty_midi.PrettyMIDI(initial_tempo=bpm, resolution=original.resolution)
        timed.instruments = original.instruments
        timed.key_signature_changes = original.key_signature_changes
        timed.time_signature_changes = original.time_signature_changes
        timed.lyrics = original.lyrics
        buffer = BytesIO()
        timed.write(buffer)
        score = converter.parse(buffer.getvalue(), format="midi", quarterLengthDivisors=(4,))
    if not score.parts:
        part = stream.Part()
        measure = stream.Measure(number=1)
        measure.append(note.Rest(quarterLength=4))
        part.append(measure)
        score.insert(0, part)
    for part in score.parts:
        for inst in list(part.recurse().getElementsByClass(instrument.Instrument)):
            if inst.activeSite is not None:
                inst.activeSite.remove(inst)
        guitar = instrument.Guitar()
        if tuning is not None:
            names = " ".join(pitch_name(pitch) for pitch in tuning)
            guitar.instrumentName = f"Guitare (scordatura {names})"
        part.insert(0, guitar)
        first = next(iter(part.getElementsByClass(stream.Measure)), part)
        for existing in list(part.recurse().getElementsByClass(clef.Clef)):
            if existing.activeSite is not None:
                existing.activeSite.remove(existing)
        first.insert(0, clef.Treble8vbClef())
        if bpm is not None:
            for mark in list(first.getElementsByClass(tempo.MetronomeMark)):
                first.remove(mark)
            first.insert(0, tempo.MetronomeMark(number=bpm))
        if beats_per_bar:
            for existing in list(first.getElementsByClass(meter.TimeSignature)):
                first.remove(existing)
            first.insert(0, meter.TimeSignature(f"{beats_per_bar}/4"))
    if title:
        score.metadata = metadata.Metadata(title=title)

    score.write("musicxml", fp=str(out_path))
    return out_path
