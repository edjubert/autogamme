# Autogamme

Autogamme (anciennement `auto_sheet`) transcrit une vidéo YouTube de guitare
classique en partition (MusicXML) et en tablature, en local. Projet personnel,
sans objectif de commercialisation ; les noms internes des paquets et binaires
restent `auto_sheet` pour l'instant.

Pipeline : `URL YouTube → audio (yt-dlp + ffmpeg) → MIDI (Basic Pitch) → MusicXML + tablature`,
ou `fichier audio local → MIDI → MusicXML + tablature`.

## Avertissement d'usage

Autogamme est un projet personnel, prévu pour des contenus dont tu détiens les
droits ou dont la licence l'autorise : tes propres vidéos, du domaine public,
du Creative Commons.

Le téléchargement d'une vidéo YouTube hors de l'application officielle est
contraire aux conditions d'utilisation de YouTube, et peut porter atteinte au
droit d'auteur selon le pays. `yt-dlp` n'est pas illégal en soi, c'est l'usage
qui l'est ou non. Ce dépôt ne versionne aucune vidéo, aucun audio et aucun
morceau transcrit sous droits.

L'application iOS ne télécharge rien. Elle reçoit des générations produites sur
macOS, importe un fichier audio local ou ouvre une tablature Guitar Pro. Ce
découpage est volontaire : l'App Store refuse en pratique les applications qui
téléchargent ou convertissent des médias de services tiers (règle 5.2.3), et
l'app macOS se distribue hors App Store. Ce texte n'est pas un avis juridique.

## Prérequis

- macOS avec Homebrew : `brew install ffmpeg yt-dlp`
- Python 3.11 recommandé (testé avec uv et CPython 3.11). Basic Pitch 0.4.0
  épingle `tensorflow-macos<2.15.1`, uniquement installable jusqu'à Python 3.11.

## Installation

```bash
uv venv --python 3.11 .venv
uv pip install --python .venv/bin/python -e '.[transcribe,render,test]'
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

# avec un accordage spécifique (6 hauteurs, corde grave -> aiguë)
auto_sheet mon_morceau.wav --out koyunbaba --tuning D2,A2,D3,A3,D4,F4

# recalculer une génération existante avec un autre accordage, sans re-transcrire
auto_sheet --rerender koyunbaba --tuning D2,A2,D3,A3,D4,F4
```

L'accordage est enregistré dans `manifest.json` (`tuning`, hauteurs MIDI) et
reprend les frettes de la tablature : la hauteur jouée vaut corde à vide +
frette, donc changer d'accordage transpose automatiquement la tablature, les
libellés de cordes, le PDF et le MIDI de lecture. La partition MusicXML reste
en hauteur réelle et indique la scordatura dans le nom de l'instrument.

Produits dans le dossier de sortie :

- `audio.wav` : piste audio extraite
- `transcription.mid` : MIDI transcrit
- `partition.musicxml` : partition (instrument Guitare, clé de sol 8vb, tempo estimé),
  à ouvrir dans MuseScore
- `partition.svg` : rendu vectoriel de la partition (Verovio), affiché dans l'app
- `tablature.pdf` : tablature en PDF (reportlab), affichée dans l'app
- `tablature.tab` : tablature ASCII (repli), accordage standard
- `lecture.mid` : MIDI de lecture dérivé de la partition écrite (hauteur =
  corde à vide + frette, temps quantifiés sur la grille de la tablature)
- `manifest.json` : métadonnées lues par l'app (titre, fichiers, `cellMs`, `bpm`, `noteCount`)

## Tests

```bash
.venv/bin/pytest
```

## Application macOS (SwiftUI)

Une app native encapsule le moteur : `app/AutoSheetApp` (package SwiftPM).

- Barre latérale : Recherche (URL + bouton Générer), Historique, Favoris,
  Accordeur (vue par défaut), Réglages.
- Détail d'une génération : Partition (SVG rendu par Verovio, affiché dans une
  WKWebView), Tablature (PDF rendu par reportlab, affiché via PDFKit, avec
  repli sur l'ASCII et curseur de lecture), Les deux, Manche (à venir).
- Lecture : AVAudioPlayer sur la piste d'origine ou AVMIDIPlayer sur
  `lecture.mid`, le MIDI dérivé de la partition écrite (synthé par défaut,
  son « bip »), au choix dans la barre de lecture, avec slider et curseur
  synchronisé sur la tablature.
- Accordeur : tap AVAudioEngine et suivi de hauteur partagé avec l'app iOS
  (`PitchTracker` dans `AutoSheetCore` : autocorrélation normalisée, filtre
  médian, hystérésis de note), accordages personnalisés (création, modification,
  suppression) avec la liste des morceaux qui les utilisent.
- Vue détail : menu « Regénérer » (recalculer la tablature/partition avec
  l'accordage courant, ou relancer la transcription depuis l'audio conservé,
  titre préservé via `--title`).
- Données : `~/Library/Application Support/auto_sheet/` (history.json,
  tunings.json, settings.json, generations/).

Le CLI écrit un `manifest.json` par génération (titre, fichiers, `cellMs`,
`noteCount`), lu par l'app.

Lancement depuis le terminal (Xcode n'est pas nécessaire) :

```bash
cd app/AutoSheetApp
./scripts/run.sh              # build release, remplace l'instance en cours, ouvre l'app
./scripts/run.sh --debug      # build debug, plus rapide en développement
./scripts/run.sh --console    # exécute au premier plan, logs dans le terminal (Ctrl-C)
```

`./scripts/make_app.sh` fabrique seulement le bundle `AutoSheetApp.app` si tu
veux l'ouvrir à la main. Le build seul se fait avec `swift build`.

Le bundle est nécessaire : un exécutable SwiftPM nu s'affiche mais ne devient
jamais l'application active, donc le clavier (saisie, Cmd+V) ne lui parvient
pas. `Info.plist` fournit l'identité de l'app et `NSMicrophoneUsageDescription`.
Pour le développement, `swift build` suffit à compiler, et Xcode peut ouvrir
`Package.swift`.

## Limites connues

- La tablature suppose l'accordage standard (EADGBE) et une guitare 24 frettes.
- La quantification en doubles croches peut arrondir des rythmes très rapides.
- Pour du PDF directement, installe MuseScore (`brew install --cask musescore`)
  puis convertis le MusicXML.
