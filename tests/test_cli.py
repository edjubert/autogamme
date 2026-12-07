import json
import subprocess
from pathlib import Path

import pretty_midi

from auto_sheet import download, render, tab_pdf, transcribe
from auto_sheet.cli import main


def test_homebrew_tools_are_used_with_a_restricted_path(monkeypatch, tmp_path: Path):
    commands = []

    def which(name, path=None):
        return f"/opt/homebrew/bin/{name}" if path == "/opt/homebrew/bin:/usr/local/bin" else None

    def run(command, **kwargs):
        commands.append(command)
        if "--skip-download" in command:
            return subprocess.CompletedProcess(command, 0, stdout="Un titre\n")
        (tmp_path / "audio.wav").write_bytes(b"audio")
        return subprocess.CompletedProcess(command, 0)

    monkeypatch.setattr(download.shutil, "which", which)
    monkeypatch.setattr(download.subprocess, "run", run)

    url = "https://www.youtube.com/watch?v=example"
    assert download.fetch_title(url) == "Un titre"
    assert download.download_audio(url, tmp_path) == tmp_path / "audio.wav"
    assert all(command[0] == "/opt/homebrew/bin/yt-dlp" for command in commands)
    ffmpeg_option = commands[1].index("--ffmpeg-location")
    assert commands[1][ffmpeg_option + 1] == "/opt/homebrew/bin/ffmpeg"


def test_local_source_in_output_and_failed_retry(monkeypatch, tmp_path: Path):
    source = tmp_path / "http-morceau.wav"
    source.write_bytes(b"audio de test")
    source_inode = source.stat().st_ino
    manifest = tmp_path / "manifest.json"

    def transcribe_audio(audio, directory):
        assert audio.read_bytes() == source.read_bytes()
        assert directory.parent == tmp_path
        midi = pretty_midi.PrettyMIDI()
        guitar = pretty_midi.Instrument(program=24)
        guitar.notes.append(pretty_midi.Note(100, 64, 0, 0.5))
        midi.instruments.append(guitar)
        path = directory / "transcription.mid"
        midi.write(str(path))
        return path

    def unavailable(*args, **kwargs):
        raise OSError("conversion indisponible")

    monkeypatch.setattr(transcribe, "transcribe", transcribe_audio)
    monkeypatch.setattr(render, "musicxml_to_svg", unavailable)
    monkeypatch.setattr(tab_pdf, "tab_to_pdf", unavailable)

    arguments = [str(source), "--out", str(tmp_path)]
    assert main(arguments) == 0
    assert source.stat().st_ino == source_inode
    previous_manifest = manifest.read_bytes()
    previous_midi = (tmp_path / "transcription.mid").read_bytes()
    data = json.loads(previous_manifest)
    assert data["files"] == {
        "audio": source.name,
        "midi": "transcription.mid",
        "playback": "lecture.mid",
        "musicxml": "partition.musicxml",
        "tab": "tablature.tab",
        "svg": None,
        "tabPdf": None,
        "tabJson": "tablature.json",
    }
    assert (data["cellMs"], data["noteCount"], data["bpm"]) == (250, 1, 60)

    def fail_after_writing(audio, directory):
        (directory / "transcription.mid").write_bytes(b"partiel")
        raise RuntimeError("transcription interrompue")

    monkeypatch.setattr(transcribe, "transcribe", fail_after_writing)
    assert main(arguments) == 1
    assert manifest.read_bytes() == previous_manifest
    assert (tmp_path / "transcription.mid").read_bytes() == previous_midi
    assert not list(tmp_path.glob(".auto_sheet-*"))
