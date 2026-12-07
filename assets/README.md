# Logo

The mark is a five-line staff whose left end waves like an audio signal and
straightens toward the right. The middle line is amber, the others are ink. It
does not use a clef or a note, and it stays readable at 64 px.

- `logo.svg`: horizontal lockup (mark plus `auto_gamme` wordmark, amber underscore).
- `logo_icon.svg`: mark alone, 512x512, transparent background, usable as a favicon.
- `logo_tile.svg`: mark on a rounded paper tile, `#F7F3EA`, for the app icon.
- `logo.png`, `logo_icon.png`, `logo_tile.png`: PNG exports (1000x320,
  1024x1024, 1024x1024).
- `logo_icon_64.png`: small-size legibility check.
- `logo_appicon_macos.svg` and `logo_appicon_macos.png`: macOS app icon master
  and preview (transparent margin, 824 rounded square on a 1024 canvas).
- `logo_appicon_ios.svg` and `logo_appicon_ios.png`: iOS app icon master and
  preview (full bleed, no alpha channel, the system applies the mask).
- `generer_icones.sh`: regenerates `app/Autogamme/AppIcon.icns` and
  `app/AutogammeiOS/Resources/Assets.xcassets/AppIcon.appiconset`.

## Proposals (`proposals/`)

- `logo_alt_v2_onde.svg`: selected direction, refined in `logo_icon.svg` with a
  decaying wave.
- `logo_alt_v1_monogramme.svg`: A with a staff as its crossbar.
- `logo_alt_v3_tondeuse.svg`: mower over a cut staff.
- `planche_finale.png`, `planche_icones.png`: comparison sheets.
- `logo_note_v1.svg` to `logo_note_v4.svg`: former note-guitar direction,
  abandoned.
- `logo_note_horizontal.svg` and `logo_note_horizontal_v4.svg`: former lockups.
- `logo_v1.svg`: former direction (tablature lines and fret 5).
- `logo_v2.svg`: former direction (note with a text cursor as its stem).
- `logo_v3.svg`: former direction (brace over a staff).
- `logo_g1.svg` to `logo_g3.svg`: earlier guitar-note explorations.

The icon script requires `rsvg-convert` (`brew install librsvg`), `iconutil`, and `ffmpeg`.

Palette: ink `#0F172A`, slate `#64748B`, amber `#F59E0B`, paper `#F7F3EA`.
