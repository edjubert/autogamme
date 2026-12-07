# Spike : observations de position de main gauche depuis la vidéo

Objectif : vérifier qu'on peut extraire des observations de position de main
gauche depuis une vidéo de guitare classique, pour **contraindre un doigté**, pas
pour transcrire. Ce dossier est autonome, il ne touche ni au workspace Rust, ni à
l'app, ni au moteur Python.

Verdict : oui, c'est exploitable comme contrainte **souple**, à trois conditions.
La position estimée est stable à environ 0,1 frette sur des fenêtres de 1,5 s. Le
repère du manche doit être recalé sur la dérive caméra, sinon l'erreur monte à
1,6 frette. La numérotation absolue des frettes repose sur une seule lecture
manuelle et vaut ± 1 frette.

## Vidéo et échantillonnage

- Source : <https://www.youtube.com/watch?v=S3GhCOWuHjY> (Thu Le, Porro),
  1920x1080, 25 fps, 127,9 s. Le morceau occupe 13,3 s à 119,5 s.
- Extraction à 3 fps : 384 frames au total, 322 dans la fenêtre jouée.
  L'horodatage de chaque frame est lu dans la sortie de `showinfo`, donc vrai par
  rapport au flux, et non déduit d'un `(i-1)/fps`.
- La vidéo n'est pas versionnée (`source-thule-porro.mp4` est ignoré).

## Repère du manche

Deux étapes, dans `calibrate_neck.py`.

1. **Quadrilatère grossier**, lu à la main sur une frame où la main est haut sur
   le manche (t = 119 s, frame 358), avec `annotate_frame.py` qui affiche une
   grille de coordonnées. Les quatre points sont dans `coarse_quad.json` :
   `nut_top`, `nut_bottom` (sillet), `far_top`, `far_bottom` (dernière frette
   visible avant la caisse). L'homographie envoie ce quadrilatère sur le carré
   unité : `u` le long du manche, `v` en travers.
2. **Ajustement de la loi des frettes.** On redresse la touche, on projette la
   brillance par colonne, on détecte les frettes comme des pics verticaux, puis
   on ajuste une projectivité 1D `u_real = (a·u + b) / (c·u + 1)` sur la loi du
   tempérament égal `u_real = 2·(1 - 2^(-n/12))`, c'est-à-dire `u_real = 1` sur la
   frette 12. L'échelle de `u` et la position exacte du sillet sont ainsi
   recalculées, le quadrilatère manuel ne sert qu'à redresser.

Résultat de l'ajustement : 11 frettes détectées (1 à 11), RMS 0,0036 en `u_real`,
résidu moyen 1,32 px sur l'image et 4,17 px au pire. Les frettes prédites tombent
donc sur les frettes réelles à 1,3 px près en moyenne, 4,2 px au pire.

Résolution du repère, en pixels par frette le long du manche :

| frette | 1 | 3 | 5 | 7 | 9 | 12 |
|---|---|---|---|---|---|---|
| px / frette | 76,5 | 62,2 | 51,3 | 42,8 | 36,0 | 28,2 |

Le côté « haut de l'image » du quadrilatère n'a pas été identifié comme grave ou
aigu. Cela ne change rien à `u`, mais interdit d'utiliser `v` comme numéro de
corde.

## Ce que mesure `detect_hands.py`

Par frame : MediaPipe HandLandmarker (modèle `hand_landmarker.task`, float16,
mode vidéo) donne jusqu'à deux mains. Pour chaque main on projette 21 landmarks
dans le repère du manche et on calcule quatre estimateurs de position (bout de
l'index, centroïde, moyenne des quatre bouts de doigts, moyenne index + majeur).
L'estimateur principal est **le bout de l'index**, qui approche la frette basse
de la position tenue.

La main fretée n'est pas choisie sur l'étiquette gauche/droite de MediaPipe. Le
modèle étiquette bien `Left` pour la main fretée sur les 293 frames retenues,
mais 9 frames sur les 289 à deux mains portent deux fois la même étiquette. La
sélection se fait donc sur la géométrie : la main qui a le plus de landmarks sur
le manche élargi, avec un centre en `v` entre -0,5 et 1,5. Une frame qui ne passe
pas ce filtre ne produit **aucune** observation plutôt qu'une frette douteuse.

La dérive caméra est estimée par ORB + RANSAC (affine partielle) contre la frame
de référence, ce qui déplace le quadrilatère. `--drift-compensate` active ce
recalage.

## Chiffres

Détection, 322 frames dans la fenêtre jouée :

| mesure | valeur |
|---|---|
| frames avec au moins une main | 322 / 322 (100 %) |
| frames avec deux mains | 289 / 322 (89,8 %) |
| frames avec une observation de main fretée exploitable | 293 / 322 (91,0 %) |
| frames sans observation | 29, toutes avec la seule main qui pince |

Stabilité de la position estimée (dérive compensée) :

| mesure | valeur |
|---|---|
| écart frame à frame, médiane | 0,226 frette |
| écart frame à frame, p90 | 2,02 frette |
| même écart après médiane sur 3 frames | 0,052 frette (p90 1,37) |
| dispersion intra-fenêtre 1,5 s, MAD médiane | 0,108 frette |
| dispersion intra-fenêtre, MAD p90 | 0,494 frette |
| fenêtres sous 0,5 frette | 89,9 % |
| fenêtres sous 1 frette | 94,9 % |

Distribution des positions (bout de l'index, 0 = sillet) : min 0,41, p05 0,95,
médiane 6,27, p95 9,46, max 11,55. 67,9 % des estimations sont à moins de 0,3
frette d'une frette entière, ce qui est cohérent avec une main posée sur des
positions. Positions les plus fréquentes : 7 (99 frames), 2 (50), 5 (46), 1 (24),
ce qui décrit une pièce tenue autour de la 7e position avec des descentes en 1re
et 2e. L'écart médian entre l'estimateur « bout de l'index » et le centroïde de
la main est de 0,87 frette, contre 1,20 frette avec la moyenne des quatre bouts
de doigts. Le centroïde est donc un mauvais estimateur de position, la paume
étant masquée par le manche.

Dérive caméra et effet du repère fixe :

| mesure | valeur |
|---|---|
| dérive estimée sur la vidéo | médiane 50,9 px, max 95,9 px |
| écart quadrilatère fixe / compensé | médiane 0,27 frette, p90 0,82, max 1,57 |
| même écart entre 13 et 30 s | 0,83 frette médiane |
| même écart entre 90 et 120 s | 0,13 frette médiane |

La caméra zoome lentement sur toute la durée. Un quadrilatère figé n'est
utilisable que sur un plan fixe ou un clip court. Voir `position-timeline.png` :
la position estimée et la dérive en dessous.

Coût de calcul sur un Mac arm64, 1080p, 3 fps : 27 ms par frame sans
compensation de dérive, 55 ms avec (ORB inclus), MediaPipe compté.

## Format d'observation proposé

`observations.example.json` est un extrait de `out/observations.json` (six
observations consécutives vers t = 60 s, plus une frame sans observation et les
quatre premières fenêtres). Extrait :

```json
{
  "time_s": 60.0,
  "frame_index": 181,
  "n_hands": 2,
  "hands": [ { "...": "les deux mains détectées, pour audit" } ],
  "position": {
    "fret": 0.917,
    "fret_centroid": 1.293,
    "fret_fingertips": 1.778,
    "fret_index_middle": 1.274,
    "u_real": 0.10317,
    "v": 0.857,
    "inside_neck": true
  },
  "confidence": 0.9948,
  "drift_px": 62.05,
  "drift_inliers": 189
}
```

Le bloc `windows` du même fichier est l'agrégat directement exploitable par
l'optimiseur : une position médiane par seconde, avec le support et la dispersion.

```json
{ "start_s": 13.0, "end_s": 13.667, "support": 3,
  "fret_median": 6.725, "fret_mad": 0.016, "confidence_mean": 0.989 }
```

Côté Rust, la contrainte tient en une structure, à ajouter plus tard dans
`rust/crates/fingering` (rien n'a été modifié ici) :

```rust
pub struct HandObservation {
    pub time_s: f64,      // temps de l'attaque, sur la grille des cellules
    pub fret: f32,        // frette décimale estimée, 0.0 = sillet
    pub confidence: f32,  // 0..1, score de détection déjà filtré
    pub spread_fret: f32, // dispersion des bouts de doigts dans la fenêtre
}
```

Utilisation prévue dans la programmation dynamique : la position de main `p`
appartient à `0..=19` à chaque attaque. L'observation ne doit pas décider des
cordes ou des frettes des notes, elle pénalise seulement l'écart entre `p` et
`fret`, par exemple `cost = -lambda * confidence * exp(-(p - fret)^2 / (2*sigma^2))`
avec `sigma` autour de 1,5 et `lambda` calé sur le coût de déplacement de main
déjà prévu. Un `confidence < 0,5` ou un écart supérieur à 2 frettes devrait être
ignoré plutôt que pénalisé.

## Limites

- **Numérotation absolue.** Le sillet est identifié à la main (bande d'os épaisse
  à la jonction manche/tête, mécaniques au-delà) et la première frette détectée
  est la frette 1, les écarts entre pics étant réguliers depuis le sillet. Tout
  le numéro absolu tient sur ces deux points, soit ± 1 frette. L'ajustement
  absorbe la position exacte du sillet, pas un mauvais choix de frette.
- **Occlusions.** La main fretée manque dans 9 % des frames, toujours quand seule
  la main qui pince est vue. La main qui pince n'est jamais confondue avec elle
  (`v` < -1, aucun landmark sur la manche), donc l'erreur est une observation
  manquante, pas une frette fausse.
- **Angle et paume cachée.** La caméra est face à la guitariste, le manche vu à
  environ 45°. La paume et le poignet sont derrière le manche, d'où l'écart de
  0,87 frette entre centroïde et bout de l'index. Le bout de l'index reste un
  proxy, faux quand un barré ou un démanché déplace la main sans bouger l'index
  de la frette basse.
- **Flou et mouvement.** À 3 fps, un démanché peut se produire entre deux frames,
  et le p90 de l'écart frame à frame vaut 2 frettes. Ce n'est pas du bruit à
  filtrer dans tous les cas, c'est parfois un vrai changement de position. Un
  lissage médian sur 3 frames ramène la médiane à 0,05 frette mais écrase les
  transitions.
- **Dérive caméra.** 96 px sur la durée, soit 1,6 frette si le repère est figé.
  Le recalage affine par le fond corrige, mais il suppose que la guitare ne bouge
  pas par rapport au fond. Vérifié à t = 18 s et t = 40 s (accord à 0,4 px entre
  un recalage sur le fond et un recalage sur la guitare seule), moins net à
  t = 60 s (16 px d'écart).
- **Une seule caméra.** Aucune information de profondeur, donc aucun moyen de
  savoir quel doigt appuie. On mesure une position de main, pas un doigté.
- **Une frame n'est pas une note.** L'estimation est par frame. La correspondance
  avec les attaques doit venir de la transcription (grille des cellules), elle
  n'est pas faite ici.

## Recommandation

Continuer, en gardant l'observation comme contrainte souple.

1. Automatiser la calibration sur deux ancres au lieu d'une : le sillet, et la
   frette 12 qui est aussi la jonction corps/manche sur une classique. Cela
   supprime la seule lecture manuelle restante et l'incertitude de ± 1 frette.
2. Recaler la dérive par segment, ou calibrer une frame par segment de plan fixe.
   Un quadrilatère par clip n'est pas tenable sur une vidéo YouTube entière.
3. Aligner les observations sur la grille des cellules de la transcription, puis
   n'en garder qu'une par segment de position stable (les `windows` font déjà ce
   travail à une seconde).
4. L'utiliser en pénalité d'émission pondérée par la confiance, jamais en
   contrainte dure, et ignorer les observations faibles.
5. Mesurer l'effet : part des cellules où la position retenue par l'optimiseur
   est à moins de 2 frettes de l'observation.

## Reproduire

```bash
cd spikes/video-hands
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python -r requirements.txt
curl -sSL -o models/hand_landmarker.task \
  https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task
yt-dlp -f "bv*[height<=1080]+ba" --merge-output-format mp4 -o "source-thule-porro.%(ext)s" \
  "https://www.youtube.com/watch?v=S3GhCOWuHjY"

./extract_frames.sh source-thule-porro.mp4 3 frames

# calibration (une fois le quadrilatère grossier lu avec annotate_frame.py)
.venv/bin/python calibrate_neck.py --frame frames/frame-000358.jpg --timestamp 119.0 \
  --coarse coarse_quad.json --fret-offset 1 --out calibration.json \
  --overlay preview/calib-overlay.png

.venv/bin/python detect_hands.py --start 13 --end 120 --drift-compensate \
  --out out/observations.json
.venv/bin/python detect_hands.py --start 13 --end 120 --out out/observations-static.json
.venv/bin/python analyze.py --plot position-timeline.png
```

## Fichiers

| fichier | rôle |
|---|---|
| `neck.py` | homographie du quadrilatère, loi des frettes, redressement |
| `calibrate_neck.py` | ajustement des frettes, écrit `calibration.json` et un overlay |
| `inspect_strip.py` | bande redressée annotée, pour régler le quadrilatère grossier |
| `annotate_frame.py` | grille de coordonnées sur une frame, pour lire les points |
| `detect_hands.py` | MediaPipe, sélection de la main, projection, JSON d'observations |
| `analyze.py` | chiffres ci-dessus, comparaison fixe / compensé, figure |
| `extract_frames.sh` | frames + horodatages exacts |
| `calibration.json` | quadrilatère et loi des frettes retenus, avec les notes de lecture |
| `coarse_quad.json` | quadrilatère manuel de départ |
| `observations.example.json` | extrait de sortie |
| `position-timeline.png` | position estimée et dérive au cours du temps |

Sont ignorés par git : la vidéo, `frames/`, `out/`, `preview/`, `.venv/` et
`models/`.
