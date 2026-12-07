"""Détection des harmoniques naturelles par pureté spectrale.

Une harmonique naturelle sonne presque comme une sinusoïde : son énergie est
concentrée sur la fondamentale et ses premiers partiels, contrairement à une
corde pincée qui produit un spectre riche. On compare donc, sur une courte
fenêtre après l'attaque, l'énergie des quatre premiers partiels à l'énergie
totale de la bande guitare.
"""

from __future__ import annotations

from pathlib import Path

from .tab import TabNote

PURITY_THRESHOLD = 0.88
WINDOW_SECONDS = 0.12
MIN_FREQUENCY = 50.0
MAX_FREQUENCY = 4000.0


def detect_harmonics(
    audio_path: Path, notes: list[TabNote], threshold: float = PURITY_THRESHOLD
) -> set[int]:
    """Retourne les indices des notes dont le spectre est quasi harmonique."""
    try:
        import librosa
        import numpy as np
    except ImportError:
        return set()
    try:
        samples, sample_rate = librosa.load(str(audio_path), sr=22050, mono=True)
    except Exception:
        return set()
    size = int(WINDOW_SECONDS * sample_rate)
    if size < 256 or len(samples) < size:
        return set()
    window_fn = np.hanning(size)
    frequencies = np.fft.rfftfreq(size, 1 / sample_rate)
    guitar_band = (frequencies >= MIN_FREQUENCY) & (frequencies <= MAX_FREQUENCY)
    indices: set[int] = set()
    for index, note in enumerate(notes):
        start = int(note.start * sample_rate)
        if start < 0 or start + size > len(samples):
            continue
        window = samples[start : start + size] * window_fn
        spectrum = np.abs(np.fft.rfft(window))
        total = float(spectrum[guitar_band].sum())
        if total <= 0:
            continue
        fundamental = 440.0 * 2 ** ((note.pitch - 69) / 12)
        partials = 0.0
        for harmonic in (1, 2, 3, 4):
            center = fundamental * harmonic
            band = (frequencies >= center * 0.97) & (frequencies <= center * 1.03)
            partials += float(spectrum[band].sum())
        if partials / total >= threshold:
            indices.add(index)
    return indices
