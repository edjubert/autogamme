# Actifs alphaTab du visualiseur Guitar Pro

Page de rendu embarquée par l'app macOS pour afficher un fichier Guitar Pro en
lecture seule (portées + tablature, curseur de lecture, son par soundfont).

## Version

**alphaTab 1.9.0**, paquet npm `@coderline/alphatab`, licence **MPL-2.0**
(`LICENSE-alphaTab.txt`). Le fichier `LICENSE-alphaTab.header.txt` reprend les
licences des bibliothèques intégrées (TinySoundFont et SFZero en MIT, Bravura en
SIL OFL 1.1). La police Bravura est sous SIL OFL 1.1
(`LICENSE-Bravura-OFL.txt`), la soundfont SONiVOX sous Apache-2.0
(`LICENSE-sonivox.txt`).

alphaTab reste dans ses propres fichiers, non modifiés : l'app se contente de
les servir et de piloter l'API publique. Les conditions MPL-2.0 sont donc
respectées sans publier le code de l'app.

## Contenu

| Fichier | Rôle | Taille |
|---|---|---|
| `alphaTab.min.js` | moteur : import GP3/4/5, GPX, GP7, gravure, lecteur | 1,2 Mo |
| `font/Bravura.woff2` (+ `woff`, `otf`) | police de gravure musicale | 310 Ko à 500 Ko |
| `soundfont/sonivox.sf3` | sons utilisés par la lecture | 977 Ko |
| `index.html`, `viewer.js` | page de rendu et pont avec Swift | 7 Ko |

Total ~3,4 Mo. Les actifs sont déclarés dans `Package.swift`
(`resources: [.copy("Resources/alphaTab")]`) et lus via `Bundle.module`.

## Régénérer

```bash
cd app/AutoSheetApp
./scripts/preparer_alphatab.sh     # retélécharge la version épinglée du paquet npm
```

Le script ne réécrit ni `index.html` ni `viewer.js`, qui sont écrits à la main.
Pour monter de version, changer `VERSION` dans le script, relancer, puis revérifier
le rendu et la lecture (voir la section « Vérification » du rapport de la
branche).

## Notes d'intégration

- La page est servie par le `WKURLSchemeHandler` de l'app sous
  `autosheet://alphatab/`. Un chargement en `file://` casse le Web Worker
  d'alphaTab et le chargement de la police : tout passe donc par ce schéma
  local, sans réseau.
- La partition ouverte est servie par le même schéma sous `autosheet://alphatab/score`,
  ce qui évite tout transfert par `evaluateJavaScript`.
- La police et la soundfont sont cherchées sous `font/` et `soundfont/` par
  rapport à la page (`core.fontDirectory`, `player.soundFont`).
- L'attribution alphaTab et les mentions de licence ne doivent pas être
  masquées ni retirées du rendu.
