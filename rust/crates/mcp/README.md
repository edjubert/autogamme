# autogamme-mcp

Local Rust MCP server that drives the Autogamme engine from an AI client
(Claude Desktop, Cursor, Zed, or a custom agent). JSON-RPC 2.0 over stdio, one
JSON request per line, nothing else on stdout (diagnostics go to stderr).

Two tool families:

- tools that delegate to the `autogamme` CLI: chapters, generation, rerender,
  rendering from `tablature.json`
- tools that read and write `tablature.json` directly: filtered reads, note
  edits, statistics, review of suspicious passages, exports

## Build

```bash
cd rust
cargo build --release -p autogamme-mcp
# binary: rust/target/release/autogamme-mcp
```

## MCP client configuration

Typical configuration (`mcpServers`):

```json
{
  "mcpServers": {
    "autogamme": {
      "command": "/Users/me/autogamme/rust/target/release/autogamme-mcp",
      "env": {
        "AUTOGAMME_WORKSPACE": "/Users/me/Music/autogamme",
        "AUTOGAMME_CLI": "/Users/me/autogamme/rust/target/release/autogamme"
      }
    }
  }
}
```

| Variable | Role | Default |
| --- | --- | --- |
| `AUTOGAMME_WORKSPACE` | Root allowed for all reads and writes | Server working directory |
| `AUTOGAMME_CLI` | Path to the `autogamme` binary | `../../target/release/autogamme` relative to the crate, otherwise `autogamme` in `PATH` |

Paths passed to tools are relative to `AUTOGAMME_WORKSPACE`, or absolute as
long as they stay under that root. They are canonicalized and checked: `..`,
symbolic links, and paths outside the root are rejected. No shell command is
executed, the CLI is launched directly with an argument list.

## Tools

| Tool | Effect |
| --- | --- |
| `chapters_list(url)` | Runs `autogamme --chapters` and returns the JSON chapter array |
| `generate(source, out, tuning?, chapter?, fingering?)` | Full generation, returns the manifest summary (title, `noteCount`, `bpm`, paths) |
| `rerender(dir, tuning?, fingering?, observations?)` | Runs `--rerender`, returns the manifest summary |
| `render_tab(dir)` | Runs `--render-tab` after editing `tablature.json` |
| `tablature_read(dir, cell_start?, cell_end?, string?, fret?)` | Notes from the document, filtered |
| `tablature_set_note(dir, cell, string, fret, harmonic?)` | Adds or replaces a note (cell >= 0, string 0-5, fret 0-24) |
| `tablature_remove_note(dir, cell, string)` | Removes a note |
| `tablature_move_note(dir, from_cell, from_string, to_cell, to_string)` | Moves a note, refused when the destination is occupied |
| `tablature_stats(dir)` | Note count, median and maximum fret, notes above 12, hand movement, density per 10 s |
| `review(dir)` | Abnormal density against tempo, hand shifts above 5 frets, out-of-range notes, candidate harmonics |
| `export(dir, format?)` | Paths of available exports (MusicXML, tablature MusicXML, PDF, SVG, MIDI, tablature) |

Every result is a single `content[0].text` block containing indented JSON. A
tool error (rejected path, missing note, CLI failure, invalid JSON) returns
`isError: true` with the message. JSON-RPC errors are reserved for the
protocol: `-32700` unreadable JSON, `-32600` invalid request, `-32601` unknown
method, `-32602` unknown params or tool.

Reading the `review` numbers:

- density: more than 6 notes in one cell, or more than 12 notes per local
  second (threshold derived from the tempo around the cell)
- hand: position gap (lowest fret of each cell) above 5 frets
- range: fret outside 0-24, MIDI pitch outside the playable range
- harmonic: fret 5, 7, 12, or 19 still marked as non-harmonic

## Session example

Input (one line per request):

```json
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"example","version":"0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"tablature_stats","arguments":{"dir":"."}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"tablature_set_note","arguments":{"dir":".","cell":2,"string":3,"fret":7}}}
```

Responses (`content[0].text` shortened):

```json
{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{"listChanged":false}},"serverInfo":{"name":"autogamme-mcp","version":"0.1.0"},"instructions":"…"}}
{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"chapters_list","description":"…","inputSchema":{"type":"object","properties":{"url":{"type":"string"}},"required":["url"],"additionalProperties":false}}]}}
{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"{\n  \"bpm\": 120.0,\n  \"densityPer10s\": 22.9,\n  \"noteCount\": 6,\n  \"medianFret\": 0.0,\n  \"maxFret\": 0,\n  \"notesAbove12\": 0,\n  \"handMovement\": {\n    \"total\": 0,\n    \"max\": 0\n  }\n}"}],"isError":false}}
{"jsonrpc":"2.0","id":4,"result":{"content":[{"type":"text","text":"{\n  \"action\": \"added\",\n  \"note\": {\n    \"cell\": 2,\n    \"string\": 3,\n    \"fret\": 7,\n    \"harmonic\": false\n  },\n  \"noteCount\": 7\n}"}],"isError":false}}
```

Typical sequence to refine a tablature:

```
chapters_list -> generate(chapter=N) -> review -> tablature_read(cell_start, cell_end)
  -> tablature_set_note / tablature_move_note / tablature_remove_note
  -> review -> render_tab -> export
```

## Tests

```bash
cd rust
cargo test -p autogamme-mcp
```

`tests/harness.rs` launches the binary, speaks JSON-RPC over stdin/stdout, and
checks:

- `initialize`, `tools/list` (11 tools and their schemas), and no response to
  notifications
- `tablature_read`, `tablature_stats`, and `review` on a copy of
  `rust/fixtures/expected_tablature.json`
- `tablature_set_note` (add then replace), `tablature_move_note`,
  `tablature_remove_note`, with the file read back from disk
- rejection of traversals (`../`, `/etc`, `subdir/../../..`) and out-of-contract
  bounds (fret 30, string 6, negative cell)
- clean JSON-RPC errors (`-32700`, `-32600`, `-32601`, `-32602`) and a missing
  CLI reported as a tool error
- `export` with and without a format filter

Unit tests also cover the path sandbox, CLI resolution, document validation,
and tool schemas.

## Limits

- No timeout on the CLI: a long generation blocks the current request, the
  client must handle its own timeout.
- `generate` inherits the CLI dependencies: `yt-dlp`, `ffmpeg`, and the ONNX
  model for transcription.
- `tablature.json` writes are not atomic (no temporary file) and not locked, so
  two concurrent edits can be lost.
- The Rust CLI does not implement `--detect-harmonics`, harmonic detection is
  limited to the suggestions from `review`.
- `review` stays heuristic: the thresholds (6 notes per cell, 12 notes/s, 5
  frets of hand movement) are crate constants, not a musical analysis.
- `chapter` only makes sense with a YouTube URL, and a local source must stay
  inside the workspace.
- No `resources`, `prompts`, or progress notifications: the corresponding lists
  are empty and calls are synchronous.
