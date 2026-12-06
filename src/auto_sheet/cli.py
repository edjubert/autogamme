"""Point d'entrée CLI : auto_sheet <url-youtube-ou-fichier> [--out dossier]."""

from __future__ import annotations

import argparse
import json
from datetime import datetime, timezone
from pathlib import Path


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

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    from .download import download_audio, fetch_title
    from .render import musicxml_to_svg
    from .score import midi_to_musicxml
    from .tab import extract_notes, write_tab
    from .tab_pdf import tab_to_pdf
    from .transcribe import transcribe

    is_url = args.source.startswith("http")
    title = fetch_title(args.source) if is_url else Path(args.source).stem

    if is_url:
        print(f"Téléchargement de l'audio de {args.source} ...")
        audio = download_audio(args.source, out_dir)
    else:
        source_path = Path(args.source)
        if not source_path.exists():
            parser.error(f"fichier introuvable: {source_path}")
        # On copie le fichier local dans le dossier de sortie pour que la
        # génération soit autonome.
        import shutil

        audio = out_dir / source_path.name
        shutil.copy(source_path, audio)

    print(f"Transcription de {audio} ...")
    midi = transcribe(audio, out_dir)

    notes, cell_duration = extract_notes(midi)
    bpm = 60.0 / (cell_duration * 4)

    xml = midi_to_musicxml(midi, out_dir / "partition.musicxml", title=title, bpm=bpm)
    tab = write_tab(midi, out_dir / "tablature.tab")
    try:
        svg = musicxml_to_svg(xml, out_dir / "partition.svg")
    except RuntimeError as exc:
        print(f"Rendu SVG ignoré : {exc}")
        svg = None
    try:
        tab_pdf = tab_to_pdf(midi, out_dir / "tablature.pdf", title=title)
    except RuntimeError as exc:
        print(f"Rendu PDF de la tablature ignoré : {exc}")
        tab_pdf = None

    manifest = {
        "source": args.source,
        "title": title,
        "createdAt": datetime.now(timezone.utc).isoformat(),
        "files": {
            "audio": audio.name,
            "midi": midi.name,
            "musicxml": xml.name,
            "tab": tab.name,
            "svg": svg.name if svg else None,
            "tabPdf": tab_pdf.name if tab_pdf else None,
        },
        "cellMs": round(cell_duration * 1000, 1),
        "noteCount": len(notes),
        "bpm": round(bpm, 1),
    }
    manifest_path = out_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")

    print("Terminé. Fichiers produits :")
    for key in ("audio", "midi", "musicxml", "svg", "tab", "tabPdf"):
        value = manifest["files"].get(key)
        if value:
            print(f"  - {out_dir / value}")
    print(f"  - {manifest_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
