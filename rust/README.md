# Moteur Rust (portage en cours)

Portage du moteur Python `src/auto_sheet` vers un binaire unique. Le moteur
Python reste la référence de comportement tant que la parité n'est pas validée.

## Organisation

| Crate | Rôle | État |
| --- | --- | --- |
| `model` | contrat partagé : grille, notes, MIDI, manifeste, `tablature.json` | fait |
| `tab` | attribution cordes/frettes, tablature ASCII | en cours |
| `render` | PDF de tablature, MIDI de lecture | en cours |
| `musicxml` | partition MusicXML sans music21 | en cours |
| `audio` | décodage, beats, mesure | fait |
| `transcribe` | HCQT + Basic Pitch ONNX | en cours |
| `cli` | orchestration `auto_sheet` | à faire (vague d'intégration) |

## Commandes

```bash
cd rust
cargo test --workspace
cargo build --release
```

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
