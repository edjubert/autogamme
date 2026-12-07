"""Test de l'estimation de pulsation depuis l'audio."""

import wave
from pathlib import Path

import numpy as np

from auto_sheet.tempo import cell_duration_from_audio, meter_from_audio


def _click_track(path: Path, bpm: float = 120.0, seconds: float = 10.0, sr: int = 22050) -> Path:
    interval = 60.0 / bpm
    samples = np.zeros(int(sr * seconds), dtype=np.float32)
    for index in range(int(seconds / interval)):
        start = int(index * interval * sr)
        click = 0.8 * np.sin(2 * np.pi * 1000 * np.arange(int(sr * 0.02)) / sr)
        samples[start : start + len(click)] = click[: len(samples) - start]
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(sr)
        handle.writeframes((samples * 32767).astype(np.int16).tobytes())
    return path


def test_cell_duration_from_click_track(tmp_path: Path):
    clicks = _click_track(tmp_path / "clicks.wav", bpm=120.0)
    cell = cell_duration_from_audio(clicks)
    assert cell is not None
    # 120 BPM : 8e de pulsation = 0.5 s / 4 = 125 ms, avec une tolérance de 25 %.
    assert 0.09 <= cell <= 0.16


def test_cell_duration_none_for_short_audio(tmp_path: Path):
    short = _click_track(tmp_path / "short.wav", seconds=0.2)
    assert cell_duration_from_audio(short) is None


def _accented_clicks(path: Path, accent_every: int, bpm: float = 120.0, seconds: float = 20.0) -> Path:
    interval = 60.0 / bpm
    sr = 22050
    samples = np.zeros(int(sr * seconds), dtype=np.float32)
    for index in range(int(seconds / interval)):
        amplitude = 0.9 if index % accent_every == 0 else 0.35
        start = int(index * interval * sr)
        click = amplitude * np.sin(2 * np.pi * 1000 * np.arange(int(sr * 0.03)) / sr)
        samples[start : start + len(click)] += click[: len(samples) - start]
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(sr)
        handle.writeframes((samples * 32767).astype(np.int16).tobytes())
    return path


def test_meter_follows_accented_beats(tmp_path: Path):
    triple = _accented_clicks(tmp_path / "trois.wav", accent_every=3)
    quadruple = _accented_clicks(tmp_path / "quatre.wav", accent_every=4)
    assert meter_from_audio(triple) == 3
    assert meter_from_audio(quadruple) == 4
