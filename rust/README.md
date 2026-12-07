# Rust engine

Single binary for the Autogamme engine: audio decoding, beat tracking,
transcription, tablature assignment, MusicXML rendering, PDF output, and Guitar
Pro import and export.

## Layout

| Crate | Role |
| --- | --- |
| `model` | Shared contract: grid, notes, MIDI, manifest, `tablature.json` |
| `tab` | String and fret assignment, ASCII tablature |
| `render` | Tablature PDF, playback MIDI |
| `musicxml` | MusicXML score and tablature |
| `audio` | Decoding, beats, meter |
| `transcribe` | Basic Pitch ONNX (CQT included in the graph) |
| `fingering` | Viterbi fingering and video observations |
| `mcp` | MCP server for tablature review and edits |
| `cli` | `autogamme` command line |

## Commands

```bash
cd rust
cargo test --workspace
cargo build --release

./target/release/autogamme --help
./scripts/autogamme.sh --help        # build and run from any directory

cargo install --path crates/cli      # install in ~/.cargo/bin

./target/release/autogamme "https://www.youtube.com/watch?v=..." --out output
./target/release/autogamme song.wav --out output --tuning D2,A2,D3,A3,D4,F4
./target/release/autogamme --rerender output --tuning E2,A2,D3,G3,B3,E4
./target/release/autogamme --render-tab output
./target/release/autogamme --no-fingering song.wav --out output   # greedy fingering
```

Requirements: `yt-dlp` and `ffmpeg` for URLs, `verovio` (Homebrew) for
`partition.svg`.

## Golden fixtures

`rust/fixtures` contains reference inputs and outputs for the test suites:
expected tablature, editable document, playback MIDI, 120 BPM clicks for 3/4
and 4/4, sine and chord audio for transcription, and Guitar Pro files. Each
crate compares its output against these files. Fixtures are committed and must
not be edited by hand.

## ONNX model

`crates/transcribe/assets/nmp.onnx`: Basic Pitch (Spotify, Apache 2.0), embedded
in the binary.

## Notes

- The ONNX graph includes CQT and HarmonicStacking: the input is raw audio, so
  no HCQT preprocessing is needed.
- `ort` is pinned to `=2.0.0-rc.10` (ONNX Runtime 1.22). Newer binaries,
  including the CoreML build, drift numerically and fail one fixture note.
- `partition.svg` uses the `verovio` binary from Homebrew when available.
