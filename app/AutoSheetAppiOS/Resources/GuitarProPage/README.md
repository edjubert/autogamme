# Page alphaTab du visualiseur iOS

Page affichée par la WKWebView du visualiseur Guitar Pro (`GuitarProViewerSheet`),
en lecture seule : portées + tablature, curseur et lecture par soundfont.

## Actifs

Le moteur (`alphaTab.min.js`), la police Bravura (`font/`) et la soundfont
(`soundfont/sonivox.sf3`) ne sont pas dupliqués ici : le projet Xcode les
référence comme *folder reference* depuis `app/AutoSheetApp/Resources/alphaTab`,
avec leurs licences (MPL-2.0, SIL OFL 1.1, Apache-2.0) et leur README. Une seule
copie dans le dépôt, celle que `app/AutoSheetApp/scripts/preparer_alphatab.sh`
régénère pour la version épinglée d'alphaTab.

Seule cette page (`index.html`, `viewer.js`) est propre à iOS :

- mise en page pour un écran étroit (marges réduites, défilement vertical) ;
- secours quand iOS refuse de démarrer l'audio sans geste dans la page : le
  bouton « Activer le son » apparaît si la position de lecture ne bouge pas.

L'app macOS garde sa propre page (`app/AutoSheetApp/Resources/alphaTab/index.html`
et `viewer.js`), inchangée.

## Protocole

La page est servie par `AlphaTabSchemeHandler` sous `autosheet://alphatab/` :

| Chemin | Contenu |
|---|---|
| `/index.html`, `/viewer.js` | cette page |
| `/alphaTab.min.js`, `/font/*`, `/soundfont/*` | actifs partagés avec l'app macOS |
| `/score` | la partition ouverte, telle quelle |

Messages envoyés à Swift (`window.webkit.messageHandlers.autosheet`) : `chargé`,
`rendu`, `lecteur`, `lecture`, `son`, `erreur`. Commandes reçues
(`window.autosheet`) : `lecturePause`, `stop`, `position`, `piste`.
`window.__etat` expose l'état du chargement aux tests d'intégration.
