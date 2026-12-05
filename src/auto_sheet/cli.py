"""Point d'entrée CLI : auto_sheet <url-youtube-ou-fichier> [--out dossier]."""

from __future__ import annotations

import argparse
from pathlib import Path


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="auto_sheet",
        description=(
            "Transcrit une vidéo YouTube de guitare classique (ou un fichier audio local) "
            "en partition MusicXML et tablature ASCII."
        ),
    )
    parser.add_argument("source", help="URL YouTube ou chemin d'un fichier audio local")
    parser.add_argument("--out", default="output", help="dossier de sortie (défaut: output)")
    args = parser.parse_args(argv)

    out_dir = Path(args.out)
    out_dir.mkdir(parents=True, exist_ok=True)

    from .download import download_audio
    from .score import midi_to_musicxml
    from .tab import write_tab
    from .transcribe import transcribe

    if args.source.startswith("http"):
        print(f"Téléchargement de l'audio de {args.source} ...")
        audio = download_audio(args.source, out_dir)
    else:
        audio = Path(args.source)
        if not audio.exists():
            parser.error(f"fichier introuvable: {audio}")

    print(f"Transcription de {audio} ...")
    midi = transcribe(audio, out_dir)

    xml = midi_to_musicxml(midi, out_dir / "partition.musicxml")
    tab = write_tab(midi, out_dir / "tablature.tab")

    print("Terminé. Fichiers produits :")
    print(f"  - {audio}")
    print(f"  - {midi}")
    print(f"  - {xml}  (partition, à ouvrir dans MuseScore)")
    print(f"  - {tab}  (tablature ASCII)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
