#!/usr/bin/env python3
"""Génère `gp5_six_notes.gp5` avec PyGuitarPro.

La fixture est écrite par une implémentation indépendante du crate Rust
`guitarpro` : si les deux lisent les mêmes notes, le fichier n'est pas seulement
cohérent avec son lecteur.

Usage, depuis la racine de `rust/` :

    python3 -m venv /tmp/venv-pygp
    /tmp/venv-pygp/bin/pip install PyGuitarPro
    /tmp/venv-pygp/bin/python fixtures/generer_gp5_six_notes.py \
        fixtures/gp5_six_notes.gp5

Contenu : accordage standard, 100 BPM, 4/4, deux mesures, six noires
(cordes 6 à 1, frettes 3 5 5 4 3 3).
"""

import sys

import guitarpro

TEMPO = 100

# (mesure, frette, corde GP numérotée 1 = aiguë)
PLAN = [
    (0, 3, 6),
    (0, 5, 5),
    (0, 5, 4),
    (0, 4, 3),
    (1, 3, 2),
    (1, 3, 1),
]


def main(out):
    song = guitarpro.Song(
        versionTuple=(5, 1, 0),
        title="Fixture GP5 six notes",
        artist="auto_sheet",
        tempo=TEMPO,
        tempoName="Moderate",
        measureHeaders=[],
        tracks=[],
    )
    track = guitarpro.Track(song, number=1, name="Guitare", fretCount=24)
    song.tracks.append(track)
    song.newMeasure()
    song.newMeasure()

    for measure_index, fret, string in PLAN:
        voice = track.measures[measure_index].voices[0]
        beat = guitarpro.Beat(voice, duration=guitarpro.Duration())
        beat.status = guitarpro.BeatStatus.normal
        beat.notes.append(
            guitarpro.Note(beat, value=fret, string=string, type=guitarpro.NoteType.normal)
        )
        voice.beats.append(beat)

    guitarpro.write(song, out)
    print(f"écrit : {out}")


if __name__ == "__main__":
    main(sys.argv[1])
