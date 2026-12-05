"""Téléchargement de l'audio d'une vidéo YouTube via yt-dlp."""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path


def fetch_title(url: str) -> str:
    """Retourne le titre de la vidéo YouTube sans rien télécharger."""
    yt_dlp = shutil.which("yt-dlp")
    if yt_dlp is None:
        return ""
    result = subprocess.run(
        [yt_dlp, "--skip-download", "--print", "%(title)s", url],
        capture_output=True,
        text=True,
        check=True,
    )
    return result.stdout.strip().splitlines()[-1] if result.stdout.strip() else ""


def download_audio(url: str, out_dir: Path) -> Path:
    """Télécharge la meilleure piste audio de l'URL et la convertit en WAV.

    Retourne le chemin du fichier audio.wav produit dans out_dir.
    """
    yt_dlp = shutil.which("yt-dlp")
    if yt_dlp is None:
        raise RuntimeError(
            "yt-dlp est introuvable. Installe-le avec : brew install yt-dlp"
        )
    out_dir.mkdir(parents=True, exist_ok=True)
    template = str(out_dir / "audio.%(ext)s")
    cmd = [
        yt_dlp,
        "-f",
        "bestaudio/best",
        "-x",
        "--audio-format",
        "wav",
        "--audio-quality",
        "0",
        "-o",
        template,
        url,
    ]
    subprocess.run(cmd, check=True)
    wav = out_dir / "audio.wav"
    if not wav.exists():
        raise RuntimeError(f"yt-dlp n'a pas produit {wav}")
    return wav
