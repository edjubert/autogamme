# auto-sheet-mcp

Serveur MCP local en Rust pour piloter le moteur auto_sheet depuis un client
IA (Claude Desktop, Cursor, Zed, un agent maison). JSON-RPC 2.0 sur stdio, une
requête JSON par ligne, rien d'autre sur stdout (les diagnostics vont sur
stderr).

Deux familles d'outils :

- ceux qui délèguent au CLI `auto-sheet-cli` : chapitres, génération,
  rerender, rendu depuis `tablature.json`
- ceux qui lisent et écrivent `tablature.json` directement : lecture filtrée,
  édition des notes, statistiques, revue des passages suspects, exports

## Compilation

```bash
cd rust
cargo build --release -p auto-sheet-mcp
# binaire : rust/target/release/auto-sheet-mcp
```

## Configuration client MCP

Configuration type (`mcpServers`) :

```json
{
  "mcpServers": {
    "auto-sheet": {
      "command": "/Users/moi/auto_sheet/rust/target/release/auto-sheet-mcp",
      "env": {
        "AUTO_SHEET_WORKSPACE": "/Users/moi/Musique/auto_sheet",
        "AUTO_SHEET_CLI": "/Users/moi/auto_sheet/rust/target/release/auto-sheet-cli"
      }
    }
  }
}
```

| Variable | Rôle | Défaut |
| --- | --- | --- |
| `AUTO_SHEET_WORKSPACE` | racine autorisée pour toutes les lectures et écritures | dossier courant du serveur |
| `AUTO_SHEET_CLI` | chemin du binaire `auto-sheet-cli` | `../../target/release/auto-sheet-cli` relatif au crate, sinon `auto-sheet-cli` dans le `PATH` |

Les chemins passés aux outils sont relatifs à `AUTO_SHEET_WORKSPACE` (ou
absolus, mais alors ils doivent rester sous cette racine). Ils sont
canonicalisés puis vérifiés : `..`, les liens symboliques et les chemins hors
racine sont refusés. Aucune commande shell n'est exécutée, le CLI est lancé
directement avec une liste d'arguments.

## Outils

| Outil | Effet |
| --- | --- |
| `chapters_list(url)` | `auto-sheet-cli --chapters` et renvoie le tableau JSON des chapitres |
| `generate(source, out, tuning?, chapter?, fingering?)` | génération complète, renvoie le résumé du manifeste (titre, `noteCount`, `bpm`, chemins) |
| `rerender(dir, tuning?, fingering?, observations?)` | relance `--rerender`, renvoie le résumé du manifeste |
| `render_tab(dir)` | relance `--render-tab` après édition de `tablature.json` |
| `tablature_read(dir, cell_start?, cell_end?, string?, fret?)` | notes du document, filtrées |
| `tablature_set_note(dir, cell, string, fret, harmonic?)` | ajoute ou remplace une note (case >= 0, corde 0-5, frette 0-24) |
| `tablature_remove_note(dir, cell, string)` | supprime une note |
| `tablature_move_note(dir, from_cell, from_string, to_cell, to_string)` | déplace une note, refus si la destination est occupée |
| `tablature_stats(dir)` | nombre de notes, médiane et maximum de frette, notes > 12, déplacement de main, densité pour 10 s |
| `review(dir)` | densité anormale vs tempo, écarts de main > 5 cases, notes hors tessiture, harmoniques candidates |
| `export(dir, format?)` | chemins des exports présents (MusicXML, MusicXML tablature, PDF, SVG, MIDI, tablature) |

Tous les résultats sont un unique bloc `content[0].text` contenant du JSON
indenté. Une erreur d'outil (chemin refusé, note absente, CLI en échec, JSON
invalide) revient en `isError: true` avec le message. Les erreurs JSON-RPC sont
réservées au protocole : `-32700` JSON illisible, `-32600` requête invalide,
`-32601` méthode inconnue, `-32602` params ou outil inconnus.

Lecture des chiffres de `review` :

- densité : plus de 6 notes sur une case, ou plus de 12 notes par seconde
  locale (seuil déduit du tempo autour de la case)
- main : écart de position (frette la plus basse de chaque case) supérieur à
  5 cases
- tessiture : frette hors 0-24, hauteur MIDI hors plage jouable
- harmonique : frette 5, 7, 12 ou 19 encore marquée non harmonique

## Exemple de session

Entrée (une ligne par requête) :

```json
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"exemple","version":"0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"tablature_stats","arguments":{"dir":"."}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"tablature_set_note","arguments":{"dir":".","cell":2,"string":3,"fret":7}}}
```

Réponses (contenu des `content[0].text` abrégé) :

```json
{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{"listChanged":false}},"serverInfo":{"name":"auto-sheet-mcp","version":"0.1.0"},"instructions":"…"}}
{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"chapters_list","description":"…","inputSchema":{"type":"object","properties":{"url":{"type":"string"}},"required":["url"],"additionalProperties":false}}]}}
{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"{\n  \"bpm\": 120.0,\n  \"densityPer10s\": 22.9,\n  \"noteCount\": 6,\n  \"medianFret\": 0.0,\n  \"maxFret\": 0,\n  \"notesAbove12\": 0,\n  \"handMovement\": {\n    \"total\": 0,\n    \"max\": 0\n  }\n}"}],"isError":false}}
{"jsonrpc":"2.0","id":4,"result":{"content":[{"type":"text","text":"{\n  \"action\": \"added\",\n  \"note\": {\n    \"cell\": 2,\n    \"string\": 3,\n    \"fret\": 7,\n    \"harmonic\": false\n  },\n  \"noteCount\": 7\n}"}],"isError":false}}
```

Enchaînement typique pour affiner une tablature :

```
chapters_list -> generate(chapter=N) -> review -> tablature_read(cell_start, cell_end)
  -> tablature_set_note / tablature_move_note / tablature_remove_note
  -> review -> render_tab -> export
```

## Tests

```bash
cd rust
cargo test -p auto-sheet-mcp
```

`tests/harness.rs` lance le binaire, dialogue en JSON-RPC sur stdin/stdout et
vérifie :

- `initialize`, `tools/list` (11 outils et leurs schémas) et l'absence de
  réponse aux notifications
- `tablature_read` / `tablature_stats` / `review` sur une copie de
  `rust/fixtures/expected_tablature.json`
- `tablature_set_note` (ajout puis remplacement), `tablature_move_note`,
  `tablature_remove_note`, avec relecture du fichier sur disque
- refus des traversals (`../`, `/etc`, `sous-dossier/../../..`) et des bornes
  hors contrat (frette 30, corde 6, case négative)
- erreurs JSON-RPC propres (`-32700`, `-32600`, `-32601`, `-32602`) et remontée
  d'un CLI introuvable
- `export` avec et sans filtre de format

Les tests unitaires couvrent en plus le bac à sable de chemins, la résolution
du CLI, la validation du document et les schémas d'outils.

## Limites

- Pas de délai d'expiration sur le CLI : une génération longue bloque la
  requête en cours, le client doit gérer son propre timeout.
- `generate` hérite des dépendances du CLI : `yt-dlp`, `ffmpeg`, et le modèle
  ONNX pour la transcription.
- Écriture de `tablature.json` non atomique (pas de fichier temporaire) et pas
  de verrou : deux éditions concurrentes peuvent se perdre.
- `--detect-harmonics` n'est pas porté par le CLI Rust, la détection
  d'harmoniques se limite aux suggestions de `review`.
- `review` reste heuristique : les seuils (6 notes par case, 12 notes/s, 5
  cases de main) sont des constantes du crate, pas une analyse musicale.
- `chapter` n'a de sens qu'avec une URL YouTube, et une source locale doit
  rester dans l'espace de travail.
- Pas de `resources`, `prompts` ni de notification de progression : les listes
  correspondantes sont vides et les appels sont synchrones.
