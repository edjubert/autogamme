"""Estimation de la pulsation depuis l'audio, pour caler la grille de tablature."""

from __future__ import annotations

from pathlib import Path


def cell_duration_from_audio(audio_path: Path) -> float | None:
    """Durée d'une case (double croche) estimée par beat tracking librosa.

    Retourne None si librosa est absent, si l'audio est trop court ou si le
    suivi de tempo échoue. La valeur est bornée entre 60 et 500 ms.
    """
    try:
        import librosa
        import numpy as np
    except ImportError:
        return None
    try:
        samples, sample_rate = librosa.load(str(audio_path), sr=22050, mono=True)
        if len(samples) < sample_rate * 2:
            return None
        _tempo, beats = librosa.beat.beat_track(y=samples, sr=sample_rate, units="time")
        if len(beats) < 4:
            return None
        beat = float(np.median(np.diff(beats)))
        cell = beat / 4
        return min(max(cell, 0.06), 0.5)
    except Exception:
        return None
