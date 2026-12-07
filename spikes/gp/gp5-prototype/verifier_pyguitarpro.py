#!/usr/bin/env python3
"""Relecture indépendante d'un .gp5 avec PyGuitarPro.

PyGuitarPro est une implémentation distincte du crate Rust `guitarpro` : si les
deux lisent le même fichier avec les mêmes notes, le fichier n'est pas seulement
auto-cohérent avec son écrivain.

Usage :
    .venv-pygp/bin/python verifier_pyguitarpro.py <fichier.gp5> <tablature.json>
"""

import json
import sys

import guitarpro


def notes_from_song(song):
    """Notes relues, replacées sur la grille du document (case, corde, frette)."""
    found = []
    for track in song.tracks:
        # Ticks absolus : la grille du document est continue d'une mesure à l'autre.
        tick = 0
        for measure in track.measures:
            for beat in measure.voices[0].beats:
                cell = tick // 240
                for note in beat.notes:
                    if note.type == guitarpro.NoteType.rest:
                        continue
                    found.append(
                        {
                            "cell": cell,
                            "string": 6 - note.string,
                            "fret": note.value,
                            "harmonic": note.effect.harmonic is not None,
                        }
                    )
                tick += beat.duration.time
    found.sort(key=lambda n: (n["cell"], n["string"]))
    return found


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    path, document = sys.argv[1], sys.argv[2]

    song = guitarpro.parse(path)
    with open(document) as handle:
        expected_doc = json.load(handle)
    expected = sorted(
        (
            {
                "cell": note["cell"],
                "string": note["string"],
                "fret": note["fret"],
                "harmonic": bool(note.get("harmonic", False)),
            }
            for note in expected_doc["notes"]
        ),
        key=lambda n: (n["cell"], n["string"]),
    )

    track = song.tracks[0]
    tuning = [string.value for string in track.strings]
    tempo = song.tempo
    signature = song.measureHeaders[0].timeSignature

    print(f"PyGuitarPro : {guitarpro.__file__}")
    print(f"titre       : {song.title!r}")
    print(f"piste       : {track.name!r}, {len(track.strings)} cordes, {track.fretCount} frettes")
    print(f"accordage   : {tuning}")
    print(f"tempo       : {tempo}")
    print(f"métrique    : {signature.numerator}/{signature.denominator.value}")
    print(f"mesures     : {len(song.measureHeaders)}")

    found = notes_from_song(song)
    print(f"notes       : {len(found)} relues, {len(expected)} attendues")

    problems = []
    if len(found) != len(expected):
        problems.append(f"nombre de notes : attendu {len(expected)}, relu {len(found)}")
    differing = [(want, got) for want, got in zip(expected, found) if want != got]
    if differing:
        problems.append(f"{len(differing)} note(s) différente(s) : {differing[:5]}")
    if tempo != round(60000 / (expected_doc.get("cellMs", 250.0) * 4)):
        problems.append(f"tempo inattendu : {tempo}")

    if problems:
        for problem in problems:
            print(f"ÉCART       : {problem}")
        return 1
    print("verdict     : OK, PyGuitarPro relit les mêmes notes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
