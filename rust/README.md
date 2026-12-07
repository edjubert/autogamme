# Moteur Rust (portage en cours)

Portage du moteur Python `src/auto_sheet` vers un binaire unique. Le moteur
Python reste la référence de comportement tant que la parité n'est pas validée.

## Organisation

| Crate | Rôle | État |
| --- | --- | --- |
| `model` | contrat partagé : grille, notes, MIDI, manifeste, `tablature.json` | fait |
| `tab` | attribution cordes/frettes, tablature ASCII | fait |
| `render` | PDF de tablature, MIDI de lecture | fait |
| `musicxml` | partition MusicXML sans music21 | fait |
| `audio` | décodage, beats, mesure | fait |
| `transcribe` | Basic Pitch ONNX (CQT incluse dans le graphe) | fait |
| `cli` | orchestration `auto_sheet` | fait |

## Commandes

```bash
cd rust
cargo test --workspace
cargo build --release

# utilisation directe
./target/release/auto-sheet-cli --help
./scripts/auto_sheet.sh --help        # build + lance depuis n'importe où

# installation dans ~/.cargo/bin
cargo install --path crates/cli

# exemples
./target/release/auto-sheet-cli "https://www.youtube.com/watch?v=..." --out sortie
./target/release/auto-sheet-cli morceau.wav --out sortie --tuning D2,A2,D3,A3,D4,F4
./target/release/auto-sheet-cli --rerender sortie --tuning E2,A2,D3,G3,B3,E4
./target/release/auto-sheet-cli --render-tab sortie
./target/release/auto-sheet-cli --no-fingering morceau.wav --out sortie   # doigté glouton historique
```

Prérequis : `yt-dlp` et `ffmpeg` pour les URL, `verovio` (Homebrew) pour
`partition.svg`.

Le CLI reproduira les options du moteur Python (`--out`, `--title`, `--tuning`,
`--rerender`, `--render-tab`, `--detect-harmonics`) et les mêmes fichiers de
sortie, pour que l'app macOS n'ait qu'à changer le chemin du binaire.

## Fixtures d'or

`rust/fixtures` contient les entrées et sorties de référence générées par le
moteur Python (tablature attendue, document éditable, MIDI de lecture, clics
120 BPM pour les mesures 3 et 4, sinusoïde et accord pour la transcription).
Chaque crate teste sa sortie contre ces fichiers.

## Modèle ONNX

`crates/transcribe/assets/nmp.onnx` : Basic Pitch (Spotify, Apache 2.0),
embarqué dans le binaire.

## Notes

- Le modèle ONNX contient le CQT et le HarmonicStacking : l'entrée est l'audio
  brut, aucun prétraitement HCQT à recoder.
- `ort` est épinglé à `=2.0.0-rc.10` (ONNX Runtime 1.22) : les binaires plus
  récents (coreml) dérivent numériquement et font échouer une note de la fixture.
- `partition.svg` passe par le binaire `verovio` (Homebrew) quand il est présent.
