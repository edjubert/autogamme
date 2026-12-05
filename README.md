# auto_sheet

Transcrire une vidéo YouTube de guitare classique en partition (MusicXML) et en
tablature ASCII, en local.

Pipeline : `URL YouTube → audio (yt-dlp + ffmpeg) → MIDI (Basic Pitch) → MusicXML + tablature`.

## Prérequis

- macOS avec Homebrew : `brew install ffmpeg yt-dlp`
- Python 3.11 recommandé (testé avec uv et CPython 3.11). Basic Pitch 0.4.0
  épingle `tensorflow-macos<2.15.1`, uniquement installable jusqu'à Python 3.11.

## Installation

```bash
uv venv --python 3.11 .venv
uv pip install --python .venv/bin/python -e '.[transcribe,test]'
```

L'extra `transcribe` installe Basic Pitch (Spotify) plus le backend ONNX
(`onnxruntime`), qui fait la transcription audio → MIDI en local avec le
modèle embarqué. Sans cet extra, seules les conversions MIDI →
partition/tablature sont disponibles.

## Utilisation

```bash
auto_sheet "https://www.youtube.com/watch?v=..." --out mon_morceau
# ou avec un fichier audio local
auto_sheet mon_morceau.wav --out mon_morceau
```

Produits dans le dossier de sortie :

- `audio.wav` : piste audio extraite
- `transcription.mid` : MIDI transcrit
- `partition.musicxml` : partition, à ouvrir dans MuseScore (qui peut aussi l'exporter en PDF)
- `tablature.tab` : tablature ASCII, accordage standard

## Tests

```bash
.venv/bin/pytest
```

## Limites connues

- La tablature suppose l'accordage standard (EADGBE) et une guitare 24 frettes.
- La quantification en doubles croches peut arrondir des rythmes très rapides.
- Pour du PDF directement, installe MuseScore (`brew install --cask musescore`)
  puis convertis le MusicXML.
