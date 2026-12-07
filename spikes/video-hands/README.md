# Spike : observations de position de main gauche depuis la vidéo

Objectif : vérifier qu'on peut extraire des observations de position de main
gauche depuis une vidéo de guitare classique, pour **contraindre un doigté**, pas
pour transcrire. Ce dossier est autonome, il ne touche ni au workspace Rust, ni à
l'app, ni au moteur Python.

La v1 (sillet et première frette comme seuls ancrages, dérive compensée par
similarité) a été livrée puis fusionnée. La v2 ajoute trois choses et les mesure :
une seconde ancre de calibration sur la jonction corps/manche (frette 12), un
recalage de dérive estimé frame par frame en homographie et comparé à un recalage
par segment, et une agrégation en fenêtres de position stable. Le livrable
`observations_porro.json` est prêt à être consommé par l'optimiseur.

Verdict : exploitable comme contrainte **souple**. Le résidu de recalage mesuré
sur les frettes tombe de 8,4 px à 2,5 px, la position estimée est stable à 0,08
frette par fenêtre, et l'erreur de numérotation absolue vaut 0,15 frette de
répétabilité sur les lectures, jusqu'à 0,8 frette sur le seul contrôle d'échelle
disponible, et 1 frette si la convention de jonction s'avérait fausse.

## Vidéo et échantillonnage

- Source : <https://www.youtube.com/watch?v=S3GhCOWuHjY> (Thu Le, Porro),
  1920x1080, 25 fps, 127,9 s. Le morceau occupe 13,3 s à 119,5 s.
- Extraction à 3 fps : 384 frames, 322 dans la fenêtre jouée. L'horodatage de
  chaque frame est lu dans la sortie de `showinfo`, donc vrai par rapport au flux.
- La vidéo et les frames ne sont pas versionnées.

## Repère du manche : deux ancres

`calibrate_neck.py` ajuste une projectivité 1D `u_real = (a·u + b) / (c·u + 1)` sur
la loi du tempérament égal `u_real = 2·(1 - 2^(-n/12))`. Deux contraintes la
fixent, il ne reste qu'un paramètre libre, calé sur les frettes détectées :

| ancre | point | `u_strip` | lecture |
|---|---|---|---|
| sillet (frette 0) | jonction manche/tête, bande d'os épaisse | 0,0000 | ± 6 px |
| jonction corps/manche (frette 12) | point triple bord de touche / table / manche | 0,7301 | ± 10 px |

Le sillet et la frette 1 viennent du quadrilatère grossier (`coarse_quad.json`) et
de la première frette détectée. Les frettes détectées sont donc assignées 1 à 11.
La jonction est lue sur une autre frame que la référence (t = 45 s), recalée à la
volée, parce que la main couvre la frette 12 sur la frame de référence.

Résidus de la calibration :

- 11 frettes détectées, 10 retenues, 1 pic rejeté (`u_strip` 0,696, à 0,32 frette
  de la frette 11 qu'il aurait dû être, donc pas une frette).
- RMS 0,0027 en `u_real`, soit 0,78 px en moyenne et 3,89 px au pire sur l'image.
- Contrôle indépendant sur la frame de référence, seuil de rejet resserré :
  10 frettes, 0,021 frette (0,81 px).
- Le modèle libre de la v1, sans ancre de frette 12, plaçait la jonction à la
  frette 11,75. L'ancre déplace donc le modèle de 0,25 frette à cet endroit.

Sensibilité au rejet des pics. Les sept premières frettes suivent la loi à
0,0004 en `u_real`, les trois dernières détections sont plus irrégulières (une est
rejetée). En ajustant sur 7, 8, 9, 10 ou 11 pics :

| pics utilisés | 7 | 8 | 9 | 10 | 11 |
|---|---|---|---|---|---|
| `a` | 1,6159 | 1,6130 | 1,6101 | 1,6072 | 1,6043 |
| frette estimée à `u_strip` = 0,5 | 7,718 | 7,713 | 7,708 | 7,703 | 7,698 |

Le choix de rejeter ou non les pics lointains déplace la position estimée de
0,02 frette. La calibration ne dépend donc pas de ce réglage.

Effet de l'ancre sur les positions estimées, à recalage identique entre la
calibration de la v1 et celle-ci : 0,03 frette de médiane, 0,19 au p90, et 0,13 de
médiane au-delà de la frette 8. L'ancre ne bouge donc presque rien là où la main
se tient (frette 7), et c'est normal : les frettes 1 à 11 fixaient déjà l'échelle
locale, l'ancre corrige l'extrémité lointaine.

## Points de contrôle et erreur absolue

Les points de contrôle ne participent pas à l'ajustement. Trois lectures
manuelles indépendantes :

| contrôle | attendu | observé | erreur |
|---|---|---|---|
| jonction lue à t = 33 s | frette 12 | frette 11,95 | − 0,05 frette |
| jonction lue à t = 75 s | frette 12 | frette 11,85 | − 0,15 frette |
| sillet de chevalet (deux bouts) | `u_real` = 2,0 | 2,019 et 2,089 | 0,9 % et 4,5 % d'échelle, soit 0,16 à 0,77 frette à la frette 12 |

Deux lectures de la même jonction sur deux frames différentes tombent à 0,1 frette
l'une de l'autre : c'est la répétabilité de la lecture à la main, et c'est le
plancher de l'erreur absolue. Le chevalet est le seul contrôle qui teste l'échelle
sur toute la longueur de corde, mais il est très extrapolé (le quadrilatère
s'arrête vers la frette 15), d'où sa fourchette large.

Bilan : 0,15 frette de répétabilité de lecture, 0,2 à 0,8 frette pour le contrôle
d'échelle, et ± 1 frette si l'instrument n'était pas joint à la frette 12. Cette
convention n'est pas vérifiable sur l'image, c'est le terme dominant.

## Recalage de la dérive

La caméra zoome lentement : 56 px de déplacement médian, 100 px au maximum. Trois
modes sont implémentés dans `registration.py` :

- `off` : quadrilatère figé de la calibration.
- `frame` : une transformation par frame contre la frame de référence.
- `segment` : deux sauts courts, la frame du milieu du segment (~10 s) étant
  recalée une fois contre la référence, puis chaque frame contre ce milieu.

Et deux modèles : similarité (rotation, échelle, translation) ou homographie
complète. Le résidu n'est pas la qualité de l'appariement ORB mais l'écart, sur le
manche, entre les frettes détectées et les frettes prédites, mesuré sur 33 frames
réparties dans le morceau :

| mode | médian | p90 | max | frames sous 1 px |
|---|---|---|---|---|
| figé | 8,38 px | 9,39 | 11,95 | 0 % |
| frame, similarité | 3,60 px | 6,19 | 11,05 | 15 % |
| segment, similarité | 3,79 px | 8,38 | 10,81 | 3 % |
| frame, homographie | 2,51 px | 4,73 | 11,10 | 27 % |
| segment, homographie | 2,69 px | 4,65 | 6,11 | 6 % |

Le recalage par frame en homographie est retenu. Le mode segment, pourtant
demandé, ne fait pas mieux ici : l'appariement global est déjà solide (266
correspondances en médiane, 153 au minimum sur 322 frames), donc le second saut
ajoute du bruit au lieu d'en retirer. Il reste disponible pour les cas où la
correspondance lointaine se dégrade, et il donne le pire cas le plus propre
(6,11 px de max contre 11,10).

Les frames de fondu, sans texture, ne donnent que quelques correspondances. Un
garde-fou reprend la dernière transformation valide quand l'appariement descend
sous 12 inliers. Il ne se déclenche jamais en mode frame (minimum mesuré 153
inliers) et une fois sur 322 en mode segment, sur la dernière frame.

Effet sur la position estimée, à recalage figé contre recalage retenu : 0,34
frette de biais médian, 0,84 au p90 et 1,64 au pire, avec un maximum entre les
frettes 4 et 8 (0,43 de médiane), là où la main passe le plus de temps.

## Agrégation en fenêtres de position stable

`stable_positions` fusionne les observations proches après un filtre médian sur 3
frames : on ferme une fenêtre dès que la position s'écarte de plus de 0,75 frette
de la médiane courante ou après un trou de plus d'une seconde. Les fenêtres plus
courtes que 0,5 s sont absorbées par la voisine quand l'écart reste sous 1 frette,
sinon écartées.

Sur ce morceau : 36 fenêtres, durée médiane 1,67 s (0,67 à 12,0 s), support médian
6 frames, 82 s couvertes sur les 107 s de musique. Ce qui manque correspond aux
frames sans main fretée détectée (9 %) et aux fenêtres trop courtes.

## Chiffres

Détection, 322 frames : 100 % avec au moins une main, 89,8 % avec deux mains,
91,0 % avec une observation de main fretée exploitable (293). Les 29 frames sans
observation n'ont que la main qui pince, jamais confondue avec la main fretée
(elle projette à `v` < −1, aucun landmark sur le manche).

Bruit de l'estimation :

| mesure | valeur |
|---|---|
| écart frame à frame, médiane | 0,192 frette |
| écart frame à frame, p90 | 1,99 frette |
| même écart après médiane sur 3 frames | 0,046 frette (p90 1,39) |
| dispersion par fenêtre, MAD médiane | 0,077 frette |
| dispersion par fenêtre, MAD p90 | 0,258 frette |
| fenêtres sous 0,5 frette | 97,2 % |
| fenêtres sous 1 frette | 100 % |

Résolution du repère, écart entre deux frettes consécutives dans l'image : 54,5 px
du sillet à la frette 1, 51,4 de 1 à 2, 40,7 de 5 à 6, 28,8 de 12 à 13. Soit 0,02
frette par pixel vers le sillet et 0,035 vers la frette 12. Le rapport entre les
deux extrémités (1,89) est presque celui de la loi physique (1,99), donc l'échelle
images est quasi constante à 1,5 px/mm : le manche est presque parallèle au plan
image. Le bruit de 0,19 frette vient donc de la détection de main (une dizaine de
pixels de tremblement sur les landmarks), pas de la géométrie.

Correction par rapport à la v1 : la table de résolution publiée alors (76,5 puis
28,2 px par frette) avait été calculée en passant `u_real` à l'homographie
inverse, sans repasser par `u_strip`. Les valeurs ci-dessus sont les bonnes.

Positions : min 0,37, p05 0,88, médiane 6,30, p95 9,69, max 11,75. 72 % des
estimations sont à moins de 0,3 frette d'une frette entière. Les positions les plus
fréquentes sont 7 (103 frames), 2 (50), 5 (49) et 1 (25) : une pièce tenue autour
de la 7e position avec des descentes en 1re et 2e.

Coût : 322 frames à 3 fps en 18,6 s avec recalage par frame en homographie, soit
environ 58 ms par frame, détection MediaPipe comprise.

## Livrable

`observations_porro.json`, 45 Ko, sans image ni vidéo : 286 observations par frame
et 36 fenêtres, plus les métadonnées de calibration (ancres, résidus, points de
contrôle, erreur absolue).

```json
{
  "time_s": 60.0,
  "frame_index": 181,
  "position": { "fret": 0.917 },
  "confidence": 0.9948
}
```

```json
{
  "start_s": 13.0, "end_s": 25.0, "duration_s": 12.0, "support": 35,
  "fret_median": 6.807, "fret_mad": 0.088,
  "fret_p10": 6.602, "fret_p90": 7.048, "confidence_mean": 0.993
}
```

Les observations sont filtrées à `confidence` ≥ 0,5, ce qui écarte 7 frames sur
293. Le bloc `calibration` du fichier porte le `projectivity_abc`, les ancres avec
leur incertitude de lecture, les résidus, les points de contrôle et le champ
`absolute_error_fret` qui résume ce qui précède.

## Format côté optimiseur

Les fenêtres sont la forme à consommer, une contrainte par position stable. Les
observations par frame restent disponibles pour l'audit ou pour un alignement plus
fin sur la grille des cellules.

```rust
pub struct HandObservation {
    pub time_s: f64,
    pub fret: f32,       // frette décimale estimée, 0.0 = sillet
    pub confidence: f32, // 0..1, détection déjà filtrée
}

pub struct HandWindow {
    pub start_s: f64,
    pub end_s: f64,
    pub support: u32,      // nombre de frames
    pub fret_median: f32,
    pub fret_mad: f32,     // dispersion intra-fenêtre
    pub confidence_mean: f32,
}
```

Intégration prévue dans la programmation dynamique de `crates/fingering` : à
chaque attaque, la position `p` appartient à `0..=19`. Une fenêtre ne décide pas
des cordes ni des frettes des notes, elle pèse seulement sur `p`, par exemple
`cost = -lambda * confidence * exp(-(p - fret_median)^2 / (2 * sigma^2))` avec
`sigma` autour de 1,5 et `lambda` calé sur le coût de déplacement de main déjà
prévu. Un `confidence_mean` sous 0,5 ou un écart supérieur à 2 frettes devrait
être ignoré plutôt que pénalisé.

Le champ `spread_fret` proposé en v1 n'est pas émis : la dispersion est portée par
`fret_mad` et `fret_p10`/`fret_p90` de la fenêtre, ce qui est plus lisible.

## Limites restantes

- **Convention de jonction.** Toute la numérotation absolue repose sur « une
  classique est jointe à la frette 12 ». C'est vrai sur cet instrument, ce n'est
  pas vérifiable sur l'image. Si c'était 13, tout se décale d'une frette.
- **Lecture manuelle.** ± 10 px par point, soit 0,1 à 0,15 frette de répétabilité
  sur la jonction. C'est le plancher de l'erreur absolue, et c'est aussi la seule
  étape non reproductible sans intervention humaine.
- **Chevalet extrapolé.** Le contrôle d'échelle le plus informatif sort du domaine
  calibré et ne vaut qu'à ± 0,8 frette.
- **Hypothèse de plan.** Le recalage s'appuie sur des correspondances prises
  surtout dans le décor. L'homographie est validée à 2,51 px sur la touche, mais
  une translation de caméra (et non un zoom ou une rotation) introduirait un écart
  dépendant de la profondeur.
- **Mode segment sans gain.** Mesuré, il ne fait pas mieux que le recalage par
  frame sur ce clip. Il n'est conservé que comme repli.
- **Occlusions.** 9 % des frames sans observation, toujours quand seule la main qui
  pince est détectée. L'erreur est une observation manquante, pas une frette fausse.
- **Doigté non résolu.** Le bout de l'index approche la frette basse de la
  position, pas le doigt qui appuie. Un barré ou un démanché déplace la main sans
  bouger cet indice, l'écart médian avec le centroïde de la main est de 0,93 frette.
- **Pas d'alignement sur les notes.** L'estimation est par frame. La
  correspondance avec les attaques doit venir de la transcription, elle n'est pas
  faite ici.
- **Couverture partielle.** Les fenêtres couvrent 82 s sur 107 s.
- **Une seule caméra.** Aucune profondeur, donc aucun moyen de savoir quel doigt
  appuie.

## Recommandation

Continuer avec la contrainte souple, en l'état du livrable.

1. Consommer `windows` dans la programmation dynamique, en pénalité d'émission
   pondérée par `confidence_mean` et `fret_mad`.
2. Aligner les fenêtres sur la grille des cellules de la transcription, puis
   garder une contrainte par segment de position stable.
3. Automatiser la lecture de la jonction, seule étape manuelle : elle est
   identifiable par le point triple bord de touche / table, détectable par
   contours, et la frette 12 lève l'ambiguïté d'échelle.
4. Mesurer l'effet : part des cellules où la position retenue par l'optimiseur est
   à moins de 2 frettes de `fret_median`.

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

# calibration : deux ancres plus points de contrôle
.venv/bin/python calibrate_neck.py --frame frames/frame-000358.jpg --timestamp 119.0 \
  --coarse coarse_quad.json --anchors anchors.json --out calibration.json \
  --overlay preview/calib-overlay.png

# résidu de recalage, tous modes
.venv/bin/python measure_registration.py --out out/registration.json

# observations, avec les variantes utiles à la comparaison
.venv/bin/python detect_hands.py --start 13 --end 120 --out out/observations.json
.venv/bin/python detect_hands.py --start 13 --end 120 --drift-mode off --out out/observations-off.json
.venv/bin/python detect_hands.py --start 13 --end 120 --drift-mode segment \
  --drift-model homography --out out/observations-segment.json

.venv/bin/python analyze.py \
  --variants off=out/observations-off.json segment=out/observations-segment.json \
  --plot position-timeline.png
.venv/bin/python build_deliverable.py

# comparaison avec la calibration de la v1, pour isoler l'effet de l'ancre
git show main:spikes/video-hands/calibration.json > out/calibration-v1.json
.venv/bin/python detect_hands.py --calibration out/calibration-v1.json \
  --drift-mode frame --drift-model affine --out out/observations-v1-affine.json
.venv/bin/python analyze.py --variants v1=out/observations-v1-affine.json
```

## Fichiers

| fichier | rôle |
|---|---|
| `neck.py` | quadrilatère du manche, homographie vers (u, v), loi des frettes |
| `fret_detect.py` | détection des frettes dans la bande redressée, ajustement ancré ou libre |
| `registration.py` | recalage de dérive (figé, par frame, par segment, similarité ou homographie) et résidu sur les frettes |
| `calibrate_neck.py` | calibration à deux ancres, points de contrôle, écrit `calibration.json` |
| `measure_registration.py` | résidu de recalage de chaque mode, écrit `out/registration.json` |
| `detect_hands.py` | MediaPipe, sélection de la main, projection, observations et fenêtres |
| `analyze.py` | chiffres ci-dessus et figure `position-timeline.png` |
| `build_deliverable.py` | assemble `observations_porro.json` |
| `annotate_frame.py` | grille de coordonnées sur une frame, pour les lectures manuelles |
| `inspect_strip.py` | bande redressée annotée, pour régler le quadrilatère grossier |
| `extract_frames.sh` | frames plus horodatages exacts |
| `anchors.json` | ancres et points de contrôle lus à la main |
| `coarse_quad.json` | quadrilatère manuel de départ |
| `calibration.json` | calibration retenue, avec ses résidus et ses contrôles |
| `observations_porro.json` | livrable pour l'optimiseur |
| `position-timeline.png` | position estimée, fenêtres stables et dérive |

Sont ignorés par git : la vidéo, `frames/`, `out/`, `preview/`, `.venv/` et
`models/`.
