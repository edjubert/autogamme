"""Transcription audio vers MIDI avec Basic Pitch (Spotify, open source, local)."""

from __future__ import annotations

from pathlib import Path


def transcribe(audio_path: Path, out_dir: Path) -> Path:
    """Transcrit un fichier audio en MIDI et retourne le chemin du fichier .mid."""
    try:
        from basic_pitch import FilenameSuffix, build_icassp_2022_model_path
        from basic_pitch.inference import predict
    except ImportError as exc:
        raise RuntimeError(
            "basic-pitch n'est pas installé. Installe l'extra avec : "
            "pip install 'auto_sheet[transcribe]'"
        ) from exc
    model_path = build_icassp_2022_model_path(FilenameSuffix.onnx)
    _model_output, midi_data, _note_events = predict(audio_path, model_path)
    midi_path = out_dir / "transcription.mid"
    midi_data.write(str(midi_path))
    return midi_path
