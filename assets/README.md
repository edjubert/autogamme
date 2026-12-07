# Logo

Direction retenue : une portée de cinq lignes dont l'extrémité gauche ondule
comme un signal audio et se redresse vers la droite. La ligne médiane est
ambre, les autres en encre. Le signe ne reprend ni clef ni note, et reste
lisible à 64 px.

- `logo.svg` : version horizontale (icône + wordmark `auto_gamme`, underscore ambre).
- `logo_icon.svg` : icône seule, 512×512, fond transparent, lisible en favicon.
- `logo_tile.svg` : icône sur tuile arrondie, fond papier `#F7F3EA`, pour
  l'icône d'application.
- `logo.png`, `logo_icon.png`, `logo_tile.png` : exports PNG (1000×320,
  1024×1024, 1024×1024).
- `logo_icon_64.png` : contrôle de lisibilité en petit.
- `logo_appicon_macos.svg` et `logo_appicon_macos.png` : master et aperçu de
  l'icône macOS (marge transparente, carré arrondi de 824 sur 1024).
- `logo_appicon_ios.svg` et `logo_appicon_ios.png` : master et aperçu de
  l'icône iOS (plein cadre, sans canal alpha, le système applique le masque).
- `generer_icones.sh` : régénère `app/AutoSheetApp/AppIcon.icns` et
  `app/AutoSheetAppiOS/Resources/Assets.xcassets/AppIcon.appiconset`.

## Propositions (`proposals/`)

- `logo_alt_v2_onde.svg` : piste retenue, déclinée dans `logo_icon.svg` avec
  une onde amortie.
- `logo_alt_v1_monogramme.svg` : A dont la barre transversale est une portée.
- `logo_alt_v3_tondeuse.svg` : tondeuse au-dessus d'une portée coupée.
- `planche_finale.png`, `planche_icones.png` : planches de comparaison.
- `logo_note_v1.svg` à `logo_note_v4.svg` : ancienne piste note-guitare,
  abandonnée.
- `logo_note_horizontal.svg` et `logo_note_horizontal_v4.svg` : anciens lockups.
- `logo_v1.svg` : ancienne piste (lignes de tablature et frette 5).
- `logo_v2.svg` : ancienne piste (note dont la hampe est un curseur de texte).
- `logo_v3.svg` : ancienne piste (accolade ouverte sur une portée).
- `logo_g1.svg` à `logo_g3.svg` : explorations guitare-note antérieures.

Palette : encre `#0F172A`, ardoise `#64748B`, ambre `#F59E0B`, papier `#F7F3EA`.
