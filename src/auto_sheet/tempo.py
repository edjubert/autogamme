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


def meter_from_audio(audio_path: Path) -> int:
    """Nombre de temps par mesure estimé (2, 3 ou 4), 4 par défaut.

    Compare l'autocorrélation de l'énergie beat-synchrone pour les mesures à
    2, 3 et 4 temps, avec une légère préférence pour 4/4.
    """
    try:
        import librosa
        import numpy as np
    except ImportError:
        return 4
    try:
        samples, sample_rate = librosa.load(str(audio_path), sr=22050, mono=True)
        if len(samples) < sample_rate * 4:
            return 4
        onset_env = librosa.onset.onset_strength(y=samples, sr=sample_rate)
        _tempo, beat_frames = librosa.beat.beat_track(
            onset_envelope=onset_env, sr=sample_rate
        )
        if len(beat_frames) < 8:
            return 4
        energies = []
        for start, end in zip(beat_frames, beat_frames[1:]):
            segment = onset_env[int(start) : int(end)]
            energies.append(float(segment.mean()) if len(segment) else 0.0)
        energies = np.asarray(energies)
        if energies.std() == 0:
            return 4
        average = float(energies.mean())
        if average <= 0:
            return 4
        # Concentration des accents : pour chaque mesure candidate, on prend la
        # phase (temps fort) dont l'énergie moyenne est la plus élevée.
        best_meter, best_score = 4, float("-inf")
        for meter in (2, 3, 4):
            if len(energies) < 2 * meter:
                continue
            strongest = max(float(energies[phase::meter].mean()) for phase in range(meter))
            score = (strongest / average) * (1.05 if meter == 4 else 1.0)
            if score > best_score:
                best_score, best_meter = score, meter
        return best_meter
    except Exception:
        return 4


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
