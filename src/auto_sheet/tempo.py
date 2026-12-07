"""Estimation de la pulsation depuis l'audio, pour caler la grille de tablature."""

from __future__ import annotations

from pathlib import Path


def _load(audio_path: Path):
    import librosa

    return librosa.load(str(audio_path), sr=22050, mono=True)


def beat_times_from_audio(audio_path: Path) -> list[float] | None:
    """Instants des beats détectés par librosa, ou None si indisponible.

    Sert de carte de tempo locale : chaque case de tablature est alors un quart
    de beat réel au lieu d'un pas fixe.
    """
    try:
        import numpy as np
    except ImportError:
        return None
    try:
        import librosa

        samples, sample_rate = _load(audio_path)
        if len(samples) < sample_rate * 2:
            return None
        _tempo, beats = librosa.beat.beat_track(y=samples, sr=sample_rate, units="time")
        if len(beats) < 4:
            return None
        return [float(value) for value in np.asarray(beats)]
    except Exception:
        return None


def cell_duration_from_audio(audio_path: Path) -> float | None:
    """Durée d'une case (double croche) estimée par beat tracking librosa.

    Retourne None si librosa est absent, si l'audio est trop court ou si le
    suivi de tempo échoue. La valeur est bornée entre 60 et 500 ms.
    """
    beats = beat_times_from_audio(audio_path)
    if not beats or len(beats) < 2:
        return None
    intervals = sorted(b - a for a, b in zip(beats, beats[1:]) if b > a)
    if not intervals:
        return None
    beat = intervals[len(intervals) // 2]
    cell = beat / 4
    return min(max(cell, 0.06), 0.5)
