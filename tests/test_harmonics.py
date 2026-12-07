"""Tests de la détection d'harmoniques et de leur rendu."""

import wave
from pathlib import Path

import numpy as np

from auto_sheet.harmonics import detect_harmonics
from auto_sheet.tab import TabNote, render_tab


def _write_audio(path: Path, samples: np.ndarray, sr: int = 22050) -> Path:
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(sr)
        handle.writeframes((samples * 32767).astype(np.int16).tobytes())
    return path


def test_pure_tone_is_detected(tmp_path: Path):
    t = np.arange(int(1.0 * 22050)) / 22050
    sine = (0.5 * np.sin(2 * np.pi * 440 * t)).astype(np.float32)
    audio = _write_audio(tmp_path / "sine.wav", sine)
    note = TabNote(start=0.05, pitch=69, string=5, fret=0, end=0.5)  # La4 = 440 Hz
    assert 0 in detect_harmonics(audio, [note], threshold=0.9)


def test_noise_is_not_detected(tmp_path: Path):
    rng = np.random.default_rng(0)
    noise = rng.normal(0, 0.3, 22050).astype(np.float32)
    audio = _write_audio(tmp_path / "noise.wav", noise)
    note = TabNote(start=0.05, pitch=69, string=5, fret=0, end=0.5)
    assert detect_harmonics(audio, [note], threshold=0.9) == set()


def test_harmonic_is_rendered_with_diamond():
    notes = [TabNote(0.0, 64, 5, 0, cell=0, harmonic=True)]
    text = render_tab(notes)
    assert "◇0" in text
