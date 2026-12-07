# alphaTab assets for the Guitar Pro viewer

Rendering page embedded in the macOS app to display a Guitar Pro file in
read-only mode: score and tablature, playback cursor, and soundfont playback.

## Version

**alphaTab 1.9.0**, npm package `@coderline/alphatab`, **MPL-2.0** license
(`LICENSE-alphaTab.txt`). `LICENSE-alphaTab.header.txt` lists the licenses of
the bundled libraries (TinySoundFont and SFZero under MIT, Bravura under SIL
OFL 1.1). The Bravura font is under SIL OFL 1.1 (`LICENSE-Bravura-OFL.txt`), and
the SONiVOX soundfont is under Apache-2.0 (`LICENSE-sonivox.txt`).

alphaTab stays in its own unmodified files. The app only serves them and drives
the public API, so the MPL-2.0 terms are met without publishing the app code.

## Contents

| File | Role | Size |
| --- | --- | --- |
| `alphaTab.min.js` | engine: GP3/4/5, GPX and GP7 import, engraving, playback | 1.2 MB |
| `font/Bravura.woff2` (plus `woff`, `otf`) | music engraving font | 310 KB to 500 KB |
| `soundfont/sonivox.sf3` | playback sounds | 977 KB |
| `index.html`, `viewer.js` | rendering page and Swift bridge | 7 KB |

About 3.4 MB in total. The assets are declared in `Package.swift`
(`resources: [.copy("Resources/alphaTab")]`) and read through `Bundle.module`.

## Regenerate

```bash
cd app/Autogamme
./scripts/preparer_alphatab.sh     # download the pinned npm package again
```

The script does not overwrite `index.html` or `viewer.js`, which are maintained
by hand. To upgrade, change `VERSION` in the script, run it, then check
rendering and playback again.

## Integration notes

- The page is served by the app's `WKURLSchemeHandler` under
  `autogamme://alphatab/`. Loading it from `file://` breaks the alphaTab Web
  Worker and the font loading, so everything goes through this local scheme,
  with no network access.
- The opened score is served by the same scheme under
  `autogamme://alphatab/score`, which avoids any transfer through
  `evaluateJavaScript`.
- The font and soundfont are looked up under `font/` and `soundfont/` relative
  to the page (`core.fontDirectory`, `player.soundFont`).
- The alphaTab attribution and license notices must not be hidden or removed
  from the rendered page.
