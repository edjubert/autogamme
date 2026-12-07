# Autogamme

Autogamme turns a classical guitar video or a local audio file into a score
(MusicXML), a tablature, and a Guitar Pro file, entirely on your machine.

Pipeline: `URL or audio file -> audio (yt-dlp + ffmpeg) -> MIDI (Basic Pitch
ONNX) -> MusicXML + tablature`.

## Legal notice

Autogamme is a personal project. Use it only on content you own or that is
licensed for this use, such as your own videos, public domain material, or
Creative Commons material.

Downloading a YouTube video outside the official app violates YouTube's terms
of service and may infringe copyright, depending on your country. `yt-dlp` is
not illegal by itself. The use you make of it may be. This repository does not
ship any video, audio, or copyrighted transcription.

The iOS app does not download anything. It receives generations produced on
macOS, imports a local audio file, or opens a Guitar Pro tablature. This split
is intentional: the App Store rejects apps that download or convert media from
third-party services (guideline 5.2.3), and the macOS app is distributed
outside the App Store. This text is not legal advice.

## Requirements

- macOS 14 or later
- A Rust toolchain (`rustup`)
- `brew install ffmpeg yt-dlp verovio`
- Xcode 16 or later and XcodeGen (`brew install xcodegen`) for the apps

## Build the engine

```bash
cd rust
cargo build --release
```

The binary is `rust/target/release/autogamme`. Install it in `~/.cargo/bin`
with:

```bash
cargo install --path crates/cli
```

## Usage

```bash
autogamme "https://www.youtube.com/watch?v=..." --out my_song
autogamme my_song.wav --out my_song

# Six pitches, low string to high string
autogamme my_song.wav --out koyunbaba --tuning D2,A2,D3,A3,D4,F4

# Recompute a generation with another tuning, without transcribing again
autogamme --rerender koyunbaba --tuning D2,A2,D3,A3,D4,F4

# Export the current generation to Guitar Pro 5
autogamme --export-gp koyunbaba --gp-out koyunbaba.gp5

# Build a shareable archive for the iOS app
autogamme --bundle koyunbaba --bundle-out koyunbaba.autogamme
```

The tuning is stored in `manifest.json` (`tuning`, MIDI pitches) and drives the
tablature frets: the played pitch is open string plus fret, so changing the
tuning transposes the tablature, string labels, PDF, and playback MIDI. The
MusicXML score keeps concert pitch and declares the scordatura in the
instrument name.

## Outputs

- `audio.wav`: extracted audio
- `transcription.mid`: transcribed MIDI
- `partition.musicxml`: score (Guitar instrument, treble clef 8vb, estimated tempo)
- `partition.svg`: vector score rendered by Verovio
- `tablature.pdf`: tablature PDF
- `tablature.tab`: ASCII tablature fallback
- `tablature.json`: editable tablature document
- `lecture.mid`: playback MIDI derived from the written score
- `manifest.json`: metadata read by the apps (title, files, `cellMs`, `bpm`, `noteCount`)

## macOS app

The native app lives in `app/Autogamme` (SwiftPM package).

- Sidebar: Search (`URL` + Generate), History, Favorites, Tuner (default), Settings.
- Detail: Score (SVG), Tablature (PDF, with ASCII fallback and playback cursor),
  Both, Neck.
- Playback: original audio or playback MIDI, source picker, slider, and cursor
  synchronized with the tablature.
- Tuner: microphone pitch tracking shared with the iOS app
  (`PitchTracker` in `AutogammeCore`), custom tunings, and a note-by-note
  reference row. Click a note to hear its MIDI pitch.
- Detail menu: Regenerate (recompute the tablature and score with the current
  tuning, or transcribe again from the preserved audio).
- Guitar Pro: open a GP3 to GP7 file in alphaTab, export the current generation
  to GP5.
- Data: `~/Library/Application Support/Autogamme/` (`history.json`,
  `tunings.json`, `settings.json`, `generations/`).

Run it from the terminal:

```bash
cd app/Autogamme
./scripts/run.sh              # build release, replace the running instance, open the app
./scripts/run.sh --debug      # faster debug build
./scripts/run.sh --console    # run in the foreground, logs in the terminal
```

`./scripts/make_app.sh` only builds the `Autogamme.app` bundle. A plain SwiftPM
executable opens a window but never becomes the active application, so keyboard
input and paste do not reach it. The bundle is required for normal use.

## iOS app

The companion app lives in `app/AutogammeiOS`.

```bash
cd app/AutogammeiOS
xcodegen generate
open AutogammeiOS.xcodeproj
```

It provides a library of imported generations, QR and `.autogamme` import,
Guitar Pro viewing through alphaTab, a tuner with custom tunings, and a
responsive native tablature and score view. It does not download YouTube
content.

## Tests

```bash
cd rust
cargo test --workspace

cd app/Autogamme
swift test
```

For the iOS app:

```bash
xcodebuild test \
  -project app/AutogammeiOS/AutogammeiOS.xcodeproj \
  -scheme AutogammeiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

## Known limitations

- The tablature assumes six strings, standard tuning by default, and a 24-fret guitar.
- Quantization to sixteenth notes can round very fast rhythms.
- The tuner tracks 70 to 400 Hz, which covers the six strings from low E to high E.
- For a score PDF, open `partition.musicxml` in MuseScore.
