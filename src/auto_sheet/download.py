"""Téléchargement de l'audio d'une vidéo YouTube via yt-dlp."""

from __future__ import annotations

import shutil
import subprocess
from pathlib import Path

SINGLE_VIDEO_OPTIONS = ("--no-playlist", "--playlist-items", "1")


def _find_tool(name: str) -> str | None:
    return shutil.which(name) or shutil.which(name, path="/opt/homebrew/bin:/usr/local/bin")


def fetch_title(url: str) -> str:
    """Retourne le titre de la vidéo YouTube sans rien télécharger."""
    yt_dlp = _find_tool("yt-dlp")
    if yt_dlp is None:
        return ""
    result = subprocess.run(
        [yt_dlp, *SINGLE_VIDEO_OPTIONS, "--skip-download", "--print", "%(title)s", "--", url],
        capture_output=True,
        text=True,
        errors="replace",
        check=True,
    )
    return result.stdout.strip().splitlines()[-1] if result.stdout.strip() else ""


def download_audio(url: str, out_dir: Path) -> Path:
    """Télécharge la meilleure piste audio de l'URL et la convertit en WAV.

    Retourne le chemin du fichier audio.wav produit dans out_dir.
    """
    yt_dlp = _find_tool("yt-dlp")
    if yt_dlp is None:
        raise RuntimeError(
            "yt-dlp est introuvable. Installe-le avec : brew install yt-dlp"
        )
    ffmpeg = _find_tool("ffmpeg")
    if ffmpeg is None:
        raise RuntimeError(
            "ffmpeg est introuvable. Installe-le avec : brew install ffmpeg"
        )
    out_dir.mkdir(parents=True, exist_ok=True)
    template = str(out_dir / "audio.%(ext)s")
    cmd = [
        yt_dlp,
        *SINGLE_VIDEO_OPTIONS,
        "--ffmpeg-location",
        ffmpeg,
        "-f",
        "bestaudio/best",
        "-x",
        "--audio-format",
        "wav",
        "--audio-quality",
        "0",
        "-o",
        template,
        "--",
        url,
    ]
    try:
        subprocess.run(cmd, check=True)
    except subprocess.CalledProcessError as exc:
        raise RuntimeError(f"Le téléchargement yt-dlp a échoué (code {exc.returncode}).") from exc
    wav = out_dir / "audio.wav"
    if not wav.is_file() or wav.stat().st_size == 0:
        raise RuntimeError(f"yt-dlp n'a pas produit {wav}")
    return wav
