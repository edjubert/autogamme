"""Point d'entrée CLI : auto_sheet <url-youtube-ou-fichier> [--out dossier]."""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import shutil
import subprocess
import sys
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from tempfile import TemporaryDirectory

PRODUCT_NAMES = {
    "transcription.mid", "lecture.mid", "partition.musicxml", "tablature.tab",
    "partition.svg", "tablature.pdf", "tablature.json", "manifest.json",
}

NOTE_SEMITONES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def _note_to_midi(value: str) -> int:
    """Convertit 'D2', 'A#3', 'Eb4' en hauteur MIDI."""
    text = value.strip()
    if not text:
        raise ValueError("note vide")
    letter = text[0].upper()
    if letter not in NOTE_SEMITONES:
        raise ValueError(f"note invalide : {value}")
    index = 1
    semitone = NOTE_SEMITONES[letter]
    while index < len(text) and text[index] in "#b":
        semitone += 1 if text[index] == "#" else -1
        index += 1
    octave = int(text[index:])
    return (octave + 1) * 12 + semitone


def _parse_tuning(value: str | None) -> list[int] | None:
    """Parse un accordage '--tuning D2,A2,D3,A3,D4,F4' (grave -> aigu)."""
    if not value:
        return None
    parts = [part.strip() for part in value.split(",") if part.strip()]
    if len(parts) != 6:
        raise ValueError("--tuning attend 6 hauteurs, de la corde grave à l'aiguë")
    tuning = []
    for part in parts:
        try:
            tuning.append(int(part))
        except ValueError:
            tuning.append(_note_to_midi(part))
    return tuning


@contextmanager
def _publish_lock(directory: Path) -> Iterator[None]:
    descriptor = os.open(directory, os.O_RDONLY)
    try:
        fcntl.flock(descriptor, fcntl.LOCK_EX)
        yield
    finally:
        os.close(descriptor)


def _publish(
    directory: Path,
    artifacts: list[Path],
    manifest: Path,
    source: Path | None,
    audio: Path,
) -> None:
    with _publish_lock(directory):
        files = []
        for path in [*artifacts, manifest]:
            if not path.is_file() or path.stat().st_size == 0:
                raise RuntimeError(f"Fichier de génération manquant ou vide : {path.name}")
            destination = directory / path.name
            if destination.is_dir():
                raise IsADirectoryError(f"Un dossier occupe le chemin {destination}")
            if source is not None and destination.exists() and destination.samefile(source):
                if path == audio:
                    continue
                raise RuntimeError(f"La génération écraserait le fichier source {source}")
            files.append((path, destination))

        # Le manifeste est la preuve d'une génération complète, y compris lors d'une relance.
        (directory / manifest.name).unlink(missing_ok=True)
        for path, destination in files:
            path.replace(destination)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="auto_sheet",
        description=(
            "Transcrit une vidéo YouTube de guitare classique (ou un fichier audio local) "
            "en partition MusicXML/SVG et tablature ASCII."
        ),
    )
    parser.add_argument("source", nargs="?", help="URL YouTube ou chemin d'un fichier audio local")
    parser.add_argument("--out", default="output", help="dossier de sortie (défaut: output)")
    parser.add_argument("--title", help="titre à utiliser dans le manifeste et la partition")
    parser.add_argument(
        "--tuning",
        help="accordage, 6 hauteurs grave -> aigu, ex. 'D2,A2,D3,A3,D4,F4'",
    )
    parser.add_argument(
        "--rerender",
        metavar="DIR",
        help="régénère les sorties d'une génération existante avec le nouvel accordage",
    )
    parser.add_argument(
        "--render-tab",
        metavar="DIR",
        help="régénère tablature, PDF et MIDI de lecture depuis tablature.json",
    )
    parser.add_argument(
        "--detect-harmonics",
        action="store_true",
        help="marque les notes dont le spectre est quasi harmonique (◇)",
    )
    args = parser.parse_args(argv)

    try:
        tuning = _parse_tuning(args.tuning)
        if args.render_tab:
            return _render_tab(Path(args.render_tab).expanduser())
        if args.rerender:
            return _rerender(
                Path(args.rerender).expanduser(), tuning, args.detect_harmonics
            )
        if not args.source:
            parser.error("source requise (URL ou fichier audio)")
        return _generate(
            args.source,
            Path(args.out).expanduser(),
            tuning,
            args.title,
            args.detect_harmonics,
        )
    except Exception as exc:
        print(f"Erreur : {exc}", file=sys.stderr)
        return 1


def _generate(
    source: str,
    out_dir: Path,
    tuning: list[int] | None = None,
    title_override: str | None = None,
    detect_harmonics: bool = False,
) -> int:
    is_url = source.lower().startswith(("http://", "https://"))
    source_path = None if is_url else Path(source).expanduser()
    if source_path is not None and not source_path.is_file():
        raise FileNotFoundError(f"fichier audio introuvable : {source_path}")

    out_dir.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix=".auto_sheet-", dir=out_dir) as temporary:
        artifacts, manifest, audio = _stage(
            source,
            source_path,
            Path(temporary),
            tuning,
            title_override,
            detect_harmonics,
        )
        _publish(out_dir, artifacts, manifest, source_path, audio)

    print("Terminé. Fichiers produits :")
    for file in [*artifacts, manifest]:
        print(f"  - {out_dir / file.name}")
    return 0


def _render_tab(directory: Path) -> int:
    """Régénère tablature ASCII, PDF et MIDI de lecture depuis tablature.json."""
    from .playback import playback_from_notes
    from .tab import render_tab
    from .tab_pdf import tab_to_pdf
    from .tablature import notes_from_document, read_document, write_document

    manifest_path = directory / "manifest.json"
    document_path = directory / "tablature.json"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"manifeste introuvable dans {directory}")
    if not document_path.is_file():
        raise FileNotFoundError(f"tablature.json introuvable dans {directory}")
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    title = data.get("title") or "tablature"
    document = read_document(document_path)
    notes, grid, tuning = notes_from_document(document)
    beats_per_bar = int(document.get("beatsPerBar") or data.get("beatsPerBar") or 4)
    bpm = grid.tempo_bpm()

    with TemporaryDirectory(prefix=".auto_sheet-", dir=directory) as temporary:
        staging = Path(temporary)
        tab = staging / "tablature.tab"
        tab.write_text(
            render_tab(notes, grid=grid, tuning=tuning, beats_per_bar=beats_per_bar),
            encoding="utf-8",
        )
        try:
            tab_pdf = tab_to_pdf(
                document_path,
                staging / "tablature.pdf",
                title=title,
                tablature=(notes, grid),
                tuning=tuning,
                grid=grid,
                beats_per_bar=beats_per_bar,
            )
        except Exception as exc:
            print(f"Rendu PDF de la tablature ignoré : {exc}")
            tab_pdf = None
        playback = playback_from_notes(notes, grid, tuning, staging / "lecture.mid")
        new_document = write_document(staging / "tablature.json", document)
        data["files"] = {
            **(data.get("files") or {}),
            "tab": tab.name,
            "tabPdf": tab_pdf.name if tab_pdf else None,
            "playback": playback.name,
            "tabJson": new_document.name,
        }
        data["cellMs"] = round(60000.0 / (bpm * 4), 1)
        data["bpm"] = round(bpm, 1)
        data["noteCount"] = len(notes)
        data["harmonicCount"] = sum(1 for note in notes if note.harmonic)
        new_manifest = staging / "manifest.json"
        new_manifest.write_text(
            json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8"
        )
        artifacts = [path for path in (tab, tab_pdf, playback) if path is not None]
        _publish(directory, artifacts, new_manifest, None, document_path)

    print("Tablature régénérée depuis tablature.json.")
    for file in [*artifacts, new_manifest]:
        print(f"  - {directory / file.name}")
    return 0


def _rerender(
    directory: Path, tuning: list[int] | None = None, detect_harmonics: bool = False
) -> int:
    """Régénère les sorties d'une génération existante sans re-transcrire.

    Réutilise transcription.mid et le manifeste du dossier, puis recalcule la
    tablature, la partition, le rendu SVG, le PDF et le MIDI de lecture avec
    le nouvel accordage.
    """
    from .playback import write_playback_midi
    from .render import musicxml_to_svg
    from .score import midi_to_musicxml
    from .tab import TUNING, extract_notes, render_tab
    from .tab_pdf import tab_to_pdf
    from .tempo import cell_duration_from_audio

    manifest_path = directory / "manifest.json"
    midi = directory / "transcription.mid"
    if not manifest_path.is_file():
        raise FileNotFoundError(f"manifeste introuvable dans {directory}")
    if not midi.is_file():
        raise FileNotFoundError(f"transcription.mid introuvable dans {directory}")
    data = json.loads(manifest_path.read_text(encoding="utf-8"))
    title = data.get("title") or "transcription"
    tuning = tuning or data.get("tuning") or TUNING

    from .grid import Grid
    from .tempo import beat_times_from_audio, meter_from_audio

    audio_name = (data.get("files") or {}).get("audio")
    audio_path = directory / audio_name if audio_name else None
    beats = (
        beat_times_from_audio(audio_path)
        if audio_path is not None and audio_path.is_file()
        else None
    )
    beats_per_bar = (
        meter_from_audio(audio_path)
        if audio_path is not None and audio_path.is_file()
        else 4
    )

    with TemporaryDirectory(prefix=".auto_sheet-", dir=directory) as temporary:
        staging = Path(temporary)
        notes, grid = extract_notes(
            midi, tuning=tuning, grid=Grid(beats=beats) if beats else None
        )
        if detect_harmonics and audio_path is not None and audio_path.is_file():
            from .harmonics import detect_harmonics as find_harmonics

            for index in find_harmonics(audio_path, notes):
                notes[index].harmonic = True
        bpm = grid.tempo_bpm()
        from .tablature import document_from_notes, write_document

        document = write_document(
            staging / "tablature.json",
            document_from_notes(notes, grid, tuning, beats_per_bar),
        )
        xml = midi_to_musicxml(
            midi,
            staging / "partition.musicxml",
            title=title,
            bpm=bpm,
            tuning=tuning,
            beats_per_bar=beats_per_bar,
        )
        tab = staging / "tablature.tab"
        tab.write_text(
            render_tab(notes, grid=grid, tuning=tuning, beats_per_bar=beats_per_bar),
            encoding="utf-8",
        )
        playback = write_playback_midi(
            midi, staging / "lecture.mid", tuning=tuning, grid=grid
        )
        try:
            svg = musicxml_to_svg(xml, staging / "partition.svg")
        except Exception as exc:
            print(f"Rendu SVG ignoré : {exc}")
            svg = None
        try:
            tab_pdf = tab_to_pdf(
                midi,
                staging / "tablature.pdf",
                title=title,
                tablature=(notes, grid),
                tuning=tuning,
                grid=grid,
                beats_per_bar=beats_per_bar,
            )
        except Exception as exc:
            print(f"Rendu PDF de la tablature ignoré : {exc}")
            tab_pdf = None

        data["files"] = {
            "audio": data.get("files", {}).get("audio"),
            "midi": midi.name,
            "playback": playback.name,
            "musicxml": xml.name,
            "tab": tab.name,
            "svg": svg.name if svg else None,
            "tabPdf": tab_pdf.name if tab_pdf else None,
            "tabJson": document.name,
        }
        data["tuning"] = tuning
        data["cellMs"] = round(60000.0 / (bpm * 4), 1)
        data["noteCount"] = len(notes)
        data["bpm"] = round(bpm, 1)
        data["beats"] = grid.beats
        data["beatsPerBar"] = beats_per_bar
        data["harmonicCount"] = sum(1 for note in notes if note.harmonic)
        new_manifest = staging / "manifest.json"
        new_manifest.write_text(
            json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8"
        )
        artifacts = [
            path for path in (xml, tab, playback, svg, tab_pdf, document) if path is not None
        ]
        _publish(directory, artifacts, new_manifest, None, midi)

    print("Accordage appliqué. Fichiers mis à jour :")
    for file in [*artifacts, new_manifest]:
        print(f"  - {directory / file.name}")
    return 0


def _stage(
    source: str,
    source_path: Path | None,
    directory: Path,
    tuning: list[int] | None = None,
    title_override: str | None = None,
    detect_harmonics: bool = False,
) -> tuple[list[Path], Path, Path]:
    from .download import download_audio, fetch_title
    from .playback import write_playback_midi
    from .render import musicxml_to_svg
    from .score import midi_to_musicxml
    from .tab import TUNING, extract_notes, render_tab
    from .tab_pdf import tab_to_pdf
    from .grid import Grid
    from .tempo import beat_times_from_audio, meter_from_audio
    from .transcribe import transcribe

    tuning = tuning or TUNING

    if source_path is None:
        print(f"Téléchargement de l'audio de {source} ...", flush=True)
        audio = download_audio(source, directory)
        try:
            title = fetch_title(source) or source
        except (OSError, subprocess.CalledProcessError):
            title = source
    else:
        title = title_override or source_path.stem
        name = source_path.name
        if name.casefold() in PRODUCT_NAMES:
            name = f"audio-{name}"
        audio = directory / name
        shutil.copy2(source_path, audio)

    print(f"Transcription de {audio.name} ...", flush=True)
    midi = transcribe(audio, directory)


    beats = beat_times_from_audio(audio)
    beats_per_bar = meter_from_audio(audio)
    notes, grid = extract_notes(midi, tuning=tuning, grid=Grid(beats=beats) if beats else None)
    if detect_harmonics:
        from .harmonics import detect_harmonics as find_harmonics

        for index in find_harmonics(audio, notes):
            notes[index].harmonic = True
    bpm = grid.tempo_bpm()

    from .tablature import document_from_notes, write_document

    document = write_document(
        directory / "tablature.json",
        document_from_notes(notes, grid, tuning, beats_per_bar),
    )

    xml = midi_to_musicxml(
        midi,
        directory / "partition.musicxml",
        title=title,
        bpm=bpm,
        tuning=tuning,
        beats_per_bar=beats_per_bar,
    )
    tab = directory / "tablature.tab"
    tab.write_text(
        render_tab(notes, grid=grid, tuning=tuning, beats_per_bar=beats_per_bar),
        encoding="utf-8",
    )
    # MIDI de lecture fidèle à la partition écrite (cordes/frettes + accordage).
    playback = write_playback_midi(
        midi, directory / "lecture.mid", tuning=tuning, grid=grid
    )
    try:
        svg = musicxml_to_svg(xml, directory / "partition.svg")
    except Exception as exc:
        print(f"Rendu SVG ignoré : {exc}")
        svg = None
    try:
        tab_pdf = tab_to_pdf(
            midi,
            directory / "tablature.pdf",
            title=title,
            tablature=(notes, grid),
            tuning=tuning,
            grid=grid,
            beats_per_bar=beats_per_bar,
        )
    except Exception as exc:
        print(f"Rendu PDF de la tablature ignoré : {exc}")
        tab_pdf = None

    manifest = {
        "source": source,
        "title": title,
        "createdAt": datetime.now(timezone.utc).isoformat(),
        "files": {
            "audio": audio.name,
            "midi": midi.name,
            "playback": playback.name,
            "musicxml": xml.name,
            "tab": tab.name,
            "svg": svg.name if svg else None,
            "tabPdf": tab_pdf.name if tab_pdf else None,
            "tabJson": document.name,
        },
        "cellMs": round(60000.0 / (bpm * 4), 1),
        "noteCount": len(notes),
        "bpm": round(bpm, 1),
        "tuning": tuning,
        "beats": grid.beats,
        "beatsPerBar": beats_per_bar,
        "harmonicCount": sum(1 for note in notes if note.harmonic),
    }
    manifest_path = directory / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")
    artifacts = [
        path
        for path in (audio, midi, playback, xml, svg, tab, tab_pdf, document)
        if path is not None
    ]
    return artifacts, manifest_path, audio


if __name__ == "__main__":
    raise SystemExit(main())
