# Spike : fichier Guitar Pro et lecture de tablature

Objectif : décider comment produire un fichier Guitar Pro et comment lire (voire
éditer) une tablature dans l'app sans réécrire un moteur de gravure en Swift.

Tout le spike vit dans `spikes/gp/`. Aucun fichier du workspace Rust, de l'app
Swift ou du moteur Python n'a été modifié.

## Verdict

| | Sortie GP5 (`guitarpro`) | MusicXML actuel | MusicXML + `<technical>` | alphaTab (WKWebView) |
|---|---|---|---|---|
| Tablature affichée | oui, native | non, portée seule | oui (alphaTab) | oui |
| Fichier ouvert par Guitar Pro / MuseScore | oui, après correctif du crate | oui, en portée | oui, en portée (MuseScore n'en fait pas une tablature) | sans objet |
| Vérifié sur ce poste | MuseScore 4.7.8 + alphaTab 1.9 + PyGuitarPro | MuseScore 4.7.8, alphaTab 1.9 | alphaTab 1.9 | WKWebView |
| Coût d'ajout | crate d'export + correctif amont | nul (déjà là) | ~1 j dans `crates/musicxml` | ~3 j côté app |

Recommandation : **alphaTab dans la WKWebView pour lire et jouer la tablature**,
**export GP5 pour le fichier Guitar Pro**, avec l'enrichissement MusicXML
(`<technical>` + `<staff-details>`) comme filet peu coûteux tant que le correctif
du crate n'est pas publié. Détail et effort en fin de document.

## 1. Écriture GP5 depuis `tablature.json`

`gp5-prototype/` est un crate Rust autonome (hors workspace) qui dépend de
[`guitarpro`](https://crates.io/crates/guitarpro) 0.6.1, MIT. Il lit
`rust/fixtures/expected_tablature.json`, construit l'arbre `Song` du crate et
écrit un `.gp5` 5.1.0, puis relit le fichier produit et compare chaque note
(case, corde, frette, harmonique) au document d'entrée.

Correspondances posées par le prototype :

| Document | Guitar Pro |
|---|---|
| `tuning[i]`, 0 = corde grave | `Track::strings`, 1 = corde aiguë, donc `tuning` inversé |
| `cell` (double croche) | ticks de 240, une case = un temps de durée 1/16 |
| `beatsPerBar` | `TimeSignature` de chaque mesure |
| `cellMs` | tempo `60000 / (cellMs * 4)`, 120 BPM par défaut |
| `fret` | `Note::value` |
| `harmonic` | `HarmonicEffect` naturelle |

```bash
cd spikes/gp/gp5-prototype
cargo run -- ../../../rust/fixtures/expected_tablature.json sortie/expected_tablature.gp5 --title Fixtures
```

Avec le correctif GP5 appliqué (voir plus bas) :

```
fichier     : sortie/expected_tablature.gp5
octets      : 1636
version     : FICHIER GUITAR PRO v5.10
tempo       : 120 BPM
métrique    : 4/4
mesures     : 2
notes       : 6
relu        : 2 mesures, 6 notes
round-trip  : OK
```

### Validation par des lecteurs indépendants

Un round-trip avec son propre écrivain ne prouve rien. Trois lecteurs ont été
confrontés au fichier produit :

| Lecteur | Résultat | Commande |
|---|---|---|
| PyGuitarPro (Python, implémentation historique) | 6 notes, accordage, tempo et métrique identiques | `gp5-prototype/verifier_pyguitarpro.py` |
| alphaTab 1.9.0 (JS, référence de la communauté) | 6 notes identiques, parsing en 5 à 6 ms | `web/verifier_alphatab.mjs` |
| MuseScore 4.7.8 (CLI, donc aussi Guitar Pro) | 1 partie, 2 mesures, hauteurs E2 A2 D3 G3 B3 E4 | `MSCORE=... ./scripts/verifier_tout.sh` |
| crate `guitarpro` (relecture) | notes, accordage, tempo identiques | `gp5-prototype` |

MuseScore a été utilisé depuis l'image disque du cask (`brew fetch --cask
musescore` puis `hdiutil attach`), sans installation. TuxGuitar n'a pas pu être
testé : son cask Homebrew est désactivé (Gatekeeper) et rien n'est installé.
Guitar Pro non plus. MuseScore ne sert donc que de proxy pour l'ouverture par un
éditeur de partitions, ce n'est pas une preuve pour Guitar Pro.

### Défaut du crate `guitarpro` 0.6.1 (bloquant pour MuseScore)

`write_int_size_string` écrit `[i32 longueur][octets]` alors que le format GP5
attend `[i32 longueur+1][octet longueur][octets]` pour les chaînes « int-size » :
nom de tempo et dix modèles d'en-tête/pied de page. La référence est
`guitarpro/io/iobase.py` de PyGuitarPro (`writeIntByteSizeString`) et
`GpBinaryHelpers.gpReadStringIntByte` d'alphaTab.

Conséquences mesurées :

- alphaTab et PyGuitarPro restent synchronisés par chance (ils consomment
  `longueur-1` octets après avoir sauté un octet) mais perdent le premier
  caractère de chaque chaîne : l'en-tête affiche `title%` au lieu du titre, le
  tempo `oderate` au lieu de `Moderate` ;
- MuseScore désynchronise le flux et n'importe **rien** : 512 parties vides, 0
  mesure ;
- après le correctif, MuseScore importe 1 partie, 2 mesures et les six cordes à
  vide correctes.

Le correctif tient en six lignes (`patches/guitarpro-0.6.1-int-size-string.diff`)
et se pose sur le cache de sources Cargo, pas sur le dépôt :

```bash
./scripts/appliquer_patch.sh          # applique (sauvegarde la source d'origine)
./scripts/appliquer_patch.sh --annuler
```

À traiter en amont (PR sur `1oglop1/guitarpro`) ou en dépendance `git` figée.
Le fichier `web/assets/expected_tablature.gp5` livré ici a été produit avec le
correctif appliqué.

### Limites du prototype

- Toutes les cases sont écrites en doubles croches : les durées réelles
  (notes tenues, silences longs, triolets) ne sont pas exprimées, la grille
  `cellMs` du moteur est déjà une quantification.
- Un document à grille irrégulière (`beats` non nul) est quantifié sur la double
  croche : GP5 ne sait pas représenter un tempo flottant.
- Une seule piste, pas d'accordage partiel, pas de percussion, harmoniques
  mappées en harmonique naturelle uniquement.
- Testé sur six notes. Le comportement sur une génération complète (415 mesures,
  ~7 200 notes) n'a pas été mesuré : c'est la première chose à faire avant de
  s'engager.

## 2. alphaTab dans une WKWebView

`web/` contient une page minimale : sélection d'un `.gp5` ou d'un `.musicxml`,
bouton lecture/pause, rendu portées + tablature, curseur de lecture, synthèse par
soundfont.

```bash
cd spikes/gp
./scripts/preparer_assets.sh          # npm install + copie de la MusicXML d'exemple
cd web && python3 -m http.server 8000 && open http://127.0.0.1:8000/index.html
```

![rendu alphaTab dans WKWebView](docs/rendu_wkwebview.png)

### Poids et licence

alphaTab 1.9.0, licence **MPL-2.0** (le fichier `LICENSE` du paquet est
explicite). Contenu à embarquer pour la tablature seule :

| Fichier | Taille |
|---|---|
| `dist/alphaTab.min.js` (cœur, rendu, lecteur) | 1,21 Mo |
| `dist/font/` (Bravura, glyphes musicaux) | 3,6 Mo |
| `dist/soundfont/sonivox.sf3` (lecture) | 0,98 Mo |
| total | ~5,8 Mo |

La soundfont SONiVOX est sous Apache-2.0 (son propre `LICENSE`). La police de
gravure est chargée depuis `fontDirectory`, la soundfont depuis
`player.soundFont` : les deux doivent être servies par l'app, pas par le réseau.

### Ce qui marche, vérifié

- Chargement `.gp5` et `.musicxml` par `api.load(Uint8Array)`.
- Rendu « portées + tablature » avec `display.staveProfile:
  alphaTab.StaveProfile.ScoreTab` (les noms textuels `'score-tab'` échouent en
  1.9, il faut les valeurs de l'énumération).
- Curseur de lecture : `player.enableCursor`, `player.scrollElement`.
- Lecture par soundfont (`player.soundFont`) : `playPause()` après `playerReady`.
- `scoreLoaded`, `renderFinished`, `playerStateChanged`, `error` suffisent comme
  surface d'intégration.
- Sur la MusicXML réelle (415 mesures, 7 222 notes, 2,16 Mo) : parsing en 57,6 ms
  dans Node. Le rendu de cette même page dans une WKWebView n'a pas été mesuré.

`web/verifier_wkwebview.swift` charge la page dans une WKWebView hors écran,
attend `renderFinished`, compare les notes relues au document et écrit une
capture. C'est le contrôle le plus proche de l'app :

```
mesures     : 2
alphaTab    : chargé
notes       : 6 relues, 6 attendues
capture     : web/sortie/rendu_wkwebview.png (43633 octets)
verdict     : OK, alphaTab rend la tablature dans une WKWebView
```

### Pièges relevés pour l'intégration dans l'app

1. **Origine.** alphaTab utilise un Web Worker et récupère police et soundfont
   par HTTP. Dans le spike, la page est servie par un petit serveur local. Un
   `loadHTMLString(_:baseURL:)` en `file://` n'a pas été testé et a de bonnes
   chances de bloquer le worker : il faudra servir la page par un
   `WKURLSchemeHandler` dédié (`autogamme://`) ou un serveur local.
2. **Modèles d'en-tête.** À l'import d'un GP5, alphaTab met les modèles en
   minuscules (`%title%`) alors que sa substitution attend `%TITLE%` : sans
   correction, aucun titre ne s'affiche. La page repart des modèles par défaut
   (`alphaTab.model.ScoreStyle.defaultHeaderAndFooter`) dans `scoreLoaded`, puis
   appelle `render()`. Ce comportement touche tous les GP5, pas seulement les
   nôtres.
3. **Hauteur écrite.** Les hauteurs du document sont des hauteurs réelles. En
   GP5, la guitare se lit une octave au-dessus : alphaTab affiche donc la portée
   une octave plus bas que la convention guitaristique. À corriger côté rendu
   (transposition d'affichage) ou en écrivant l'accordage à l'octave supérieure.
4. **Poids.** 5,8 Mo d'actifs à intégrer au bundle, dont 3,6 Mo de police.
5. **Lecture.** alphaTab lit la partition, donc il remplace `AVMIDIPlayer` pour
   le MIDI de lecture. La synchronisation avec l'audio d'origine reste à écrire.

### Édition

alphaTab ne fournit pas d'éditeur : pas de saisie au clic, pas d'insertion de
notes, pas de poignées. Le modèle JS est mutable (on peut changer une frette et
re-rendre) mais toute interaction d'édition serait à écrire dans l'app, par
exemple en récupérant les coordonnées d'un temps (`api.getBeatAtPos`) pour
placer une surcouche HTML. Si l'édition devient l'exigence principale, garder
l'éditeur maison sur `tablature.json` et n'utiliser alphaTab que pour le rendu
et la lecture est plus court.

## 3. MusicXML existant

L'export MusicXML actuel (`crates/musicxml`) est accepté partout mais ne contient
ni `<technical>`, ni `<staff-details>` (vérifié : 0 occurrence dans
`rust/sortie/partition.musicxml`, 2,16 Mo, 415 mesures, 9 487 notes dont 7 222
avec hauteur).

| Import | Résultat |
|---|---|
| MuseScore 4.7.8 CLI, `partition.musicxml` → `.musicxml` | 415 mesures, 7 222 notes conservées, 2,51 s, une seule portée, aucune tablature |
| alphaTab 1.9 (Node) | 415 mesures, 7 222 notes, 57,6 ms, `tuning` vide donc pas de tablature |
| alphaTab 1.9, MusicXML minimal avec `<staff-details>` + `<technical><string><fret>` | accordage `[64,59,55,50,45,40]` reconnu, `showTablature: true`, cordes et frettes correctes |

Conclusion : sans `<technical>`, la MusicXML ne peut pas produire de tablature,
ni dans MuseScore ni dans alphaTab. Avec `<technical>` et `<staff-details>`,
alphaTab restitue la tablature, MuseScore non (il garde une portée simple, il
faut lui ajouter la portée de tablature liée à la main). L'ajout dans
`crates/musicxml` est petit : `<staff-details>` dans `<attributes>`,
`<technical><string>…</string><fret>…</fret></technical>` par note, plus
`<staff>` si deux portées.

## 4. Recommandation

1. **Lecture dans l'app : alphaTab dans la WKWebView.** Une seule vue pour les
   portées et la tablature, curseur de lecture, soundfont, GP5 et MusicXML.
   Remplace à terme le PDF de tablature (PDFKit) et le SVG Verovio, et supprime
   le repli ASCII. Licence MPL-2.0, compatible avec une app propriétaire tant
   qu'alphaTab reste dans des fichiers séparés et que ses modifications, s'il y
   en a, sont publiées.
2. **Fichier Guitar Pro : export GP5 depuis le crate `guitarpro`**, une fois le
   correctif `int-size-string` accepté en amont (ou figé dans un fork). À
   défaut de correctif, le fichier produit est refusé par MuseScore, donc
   probablement par Guitar Pro : ce n'est pas une option tant que ce n'est pas
   réglé.
3. **Filet immédiat : enrichir la MusicXML** de `<staff-details>` et
   `<technical>`. Une journée dans `crates/musicxml`, aucun nouveau format, et
   alphaTab affiche la tablature dès aujourd'hui. C'est la seule voie qui ne
   dépend d'aucune correction tierce.

Si l'exigence « ouvrir dans Guitar Pro » est ferme, faire 2 et 3 en parallèle :
GP5 pour le fichier, MusicXML enrichi comme sortie secondaire qui reste lisible
par MuseScore et Verovio.

## 5. Estimation d'effort

Hypothèse : un développeur qui connaît le dépôt, hors temps de revue amont.

| Chantier | Détail | Effort |
|---|---|---|
| `crates/gp` (export GP5) | mapping document → `Song`, durées réelles, harmoniques, multi-pistes, tests de round-trip | 2 à 3 j |
| Correctif crate `guitarpro` | PR amont ou dépendance `git` figée, tests de non-régression | 0,5 j + délai de publication |
| Intégration alphaTab dans l'app | actifs dans le bundle, `WKURLSchemeHandler`, curseur, lecture, états, tests d'écran | 2 à 3 j |
| MusicXML enrichi | `<staff-details>`, `<technical>`, `<staff>`, tests | 1 j |
| Remplacement du PDF/PDFKit par la vue alphaTab | suppression du rendu reportlab côté app, repli ASCII | 1 à 2 j |
| Édition dans l'app (si retenue) | surcouche d'interaction sur `tablature.json`, pas dans alphaTab | 4 à 6 j |

Chemin minimal « lire et jouer la tablature » : MusicXML enrichi + alphaTab, 3 à
4 j. Chemin « fichier Guitar Pro » : + 3 j, conditionné au correctif amont.

## 6. Ce qui n'a pas été vérifié

- Ouverture réelle dans Guitar Pro et TuxGuitar (absents, cask TuxGuitar
  désactivé). MuseScore sert de proxy.
- Rendu et lecture d'un GP5 de taille réelle (415 mesures) dans la WKWebView,
  et consommation mémoire de la page.
- Chargement de la page en `file://` : le spike passe par un serveur HTTP local.
- Écriture d'un GPX/GP7 (le crate sait faire, non testé) : utile si une version
  récente de Guitar Pro est visée.
- Comportement des ternaires et des triolets dans l'export GP5.

## 7. Rejouer la validation

```bash
cd spikes/gp
python3 -m venv .venv-pygp && .venv-pygp/bin/pip install PyGuitarPro
./scripts/preparer_assets.sh
./scripts/appliquer_patch.sh
cd gp5-prototype && cargo fetch && cd ..
./scripts/verifier_tout.sh
# avec MuseScore 4 :
MSCORE="/Applications/MuseScore 4.app/Contents/MacOS/mscore" ./scripts/verifier_tout.sh
```

## Fichiers

```
spikes/gp/
├── README.md
├── gp5-prototype/          # crate Rust : document -> .gp5 + round-trip
│   ├── src/{main,tabdoc,gp5}.rs
│   ├── verifier_pyguitarpro.py
│   └── sortie/expected_tablature.gp5
├── web/                    # page alphaTab + contrôles
│   ├── index.html
│   ├── verifier_alphatab.mjs
│   ├── verifier_wkwebview.swift
│   └── assets/
├── patches/guitarpro-0.6.1-int-size-string.diff
├── scripts/{appliquer_patch,preparer_assets,verifier_tout}.sh
└── docs/rendu_wkwebview.png
```
