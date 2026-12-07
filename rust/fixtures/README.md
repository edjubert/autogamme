# Fixtures d'or

Comparaisons entre le moteur Python (référence) et le portage Rust.

- `tiny.mid` : six cordes à vide (Mi2, La2, Ré3, Sol3, Si3, Mi4), 0,5 s d'écart.
- `expected_tab.txt` : tablature ASCII attendue (accordage standard, 4/4).
- `expected_tablature.json` : document éditable attendu.
- `expected_playback.mid` / `expected_playback_notes.json` : MIDI de lecture
  attendu (hauteurs et débuts de notes).
- `click_120.wav` : clics à 120 BPM, accents tous les 4 temps (mesure 4).
- `click_three.wav` : clics à 120 BPM, accents tous les 3 temps (mesure 3).
- `sine_440.wav` : sinusoïde 440 Hz (2 s), pour un test de transcription
  (Basic Pitch doit détecter un La4).

Générés avec le moteur Python du dépôt ; ne pas les modifier à la main.
- `guitar_chord.wav` : accord Mi2 + La2 + Ré3 (1,5 s), notes de référence dans
  `expected_guitar_chord_notes.json` (4 notes détectées par Basic Pitch).
- `expected_sine_440_notes.json` : La4 détecté par Basic Pitch sur la sinusoïde.
- `click_subdiv.wav` : clics à 120 BPM avec une subdivision à 240 (clics toutes
  les 0,25 s, accents sur les temps). Le beat tracker doit renvoyer 120 BPM
  (intervalles ~0,5 s), pas 240 : c'est le test d'octave rythmique.
- `yt_metadata_chapters.json` : sortie de `yt-dlp --skip-download --dump-json`
  réduite au strict nécessaire (titre, durée, 3 chapitres). Le troisième
  chapitre n'a pas de `end_time` : sa borne haute vient de la durée de la vidéo.
  Écrit à la main, pas issu du moteur Python.
- `gp5_six_notes.gp5` : import Guitar Pro 5. Accordage standard, 100 BPM, 4/4,
  deux mesures, six noires (cordes 6 à 1, frettes 3 5 5 4 3 3). Écrit par
  `generer_gp5_six_notes.py` avec PyGuitarPro, donc pas par le crate `guitarpro`
  qui le relit dans les tests du CLI.
