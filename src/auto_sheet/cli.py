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
    "partition.svg", "tablature.pdf", "manifest.json",
}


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
    parser.add_argument("source", help="URL YouTube ou chemin d'un fichier audio local")
    parser.add_argument("--out", default="output", help="dossier de sortie (défaut: output)")
    args = parser.parse_args(argv)

    try:
        return _generate(args.source, Path(args.out).expanduser())
    except Exception as exc:
        print(f"Erreur : {exc}", file=sys.stderr)
        return 1


def _generate(source: str, out_dir: Path) -> int:
    is_url = source.lower().startswith(("http://", "https://"))
    source_path = None if is_url else Path(source).expanduser()
    if source_path is not None and not source_path.is_file():
        raise FileNotFoundError(f"fichier audio introuvable : {source_path}")

    out_dir.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix=".auto_sheet-", dir=out_dir) as temporary:
        artifacts, manifest, audio = _stage(source, source_path, Path(temporary))
        _publish(out_dir, artifacts, manifest, source_path, audio)

    print("Terminé. Fichiers produits :")
    for file in [*artifacts, manifest]:
        print(f"  - {out_dir / file.name}")
    return 0


def _stage(
    source: str,
    source_path: Path | None,
    directory: Path,
) -> tuple[list[Path], Path, Path]:
    from .download import download_audio, fetch_title
    from .playback import write_playback_midi
    from .render import musicxml_to_svg
    from .score import midi_to_musicxml
    from .tab import extract_notes, render_tab
    from .tab_pdf import tab_to_pdf
    from .transcribe import transcribe

    if source_path is None:
        print(f"Téléchargement de l'audio de {source} ...", flush=True)
        audio = download_audio(source, directory)
        try:
            title = fetch_title(source) or source
        except (OSError, subprocess.CalledProcessError):
            title = source
    else:
        title = source_path.stem
        name = source_path.name
        if name.casefold() in PRODUCT_NAMES:
            name = f"audio-{name}"
        audio = directory / name
        shutil.copy2(source_path, audio)

    print(f"Transcription de {audio.name} ...", flush=True)
    midi = transcribe(audio, directory)

    notes, cell_duration = extract_notes(midi)
    bpm = 60.0 / (cell_duration * 4)

    xml = midi_to_musicxml(midi, directory / "partition.musicxml", title=title, bpm=bpm)
    tab = directory / "tablature.tab"
    tab.write_text(render_tab(notes, cell_duration), encoding="utf-8")
    # MIDI de lecture fidèle à la partition écrite (cordes/frettes + accordage).
    playback = write_playback_midi(midi, directory / "lecture.mid")
    try:
        svg = musicxml_to_svg(xml, directory / "partition.svg")
    except Exception as exc:
        print(f"Rendu SVG ignoré : {exc}")
        svg = None
    try:
        tab_pdf = tab_to_pdf(
            midi, directory / "tablature.pdf", title=title, tablature=(notes, cell_duration)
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
        },
        "cellMs": round(cell_duration * 1000, 1),
        "noteCount": len(notes),
        "bpm": round(bpm, 1),
    }
    manifest_path = directory / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")
    artifacts = [path for path in (audio, midi, playback, xml, svg, tab, tab_pdf) if path is not None]
    return artifacts, manifest_path, audio


if __name__ == "__main__":
    raise SystemExit(main())
