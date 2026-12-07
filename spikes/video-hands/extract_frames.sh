#!/usr/bin/env bash
# Extrait des frames JPEG d'une vidéo à un débit donné et écrit l'horodatage
# exact de chaque frame (fichier timestamps.txt, une valeur par frame).
#
#   ./extract_frames.sh source-thule-porro.mp4 3 frames
#
# Frame N (1-based, cf. frame-%06d.jpg) correspond à la ligne N de
# frames/timestamps.txt. Les temps viennent de `showinfo`, donc du flux réel et
# non d'une hypothèse (i-1)/fps.
set -euo pipefail

VIDEO="${1:?usage: extract_frames.sh <video> [fps] [dossier_sortie]}"
FPS="${2:-3}"
OUT="${3:-frames}"

mkdir -p "$OUT"
rm -f "$OUT"/frame-*.jpg "$OUT"/timestamps.txt "$OUT"/showinfo.log

ffmpeg -hide_banner -nostdin -loglevel info -i "$VIDEO" \
  -vf "fps=${FPS},showinfo" -q:v 2 "$OUT/frame-%06d.jpg" 2> "$OUT/showinfo.log"

grep -o 'pts_time:[0-9.]*' "$OUT/showinfo.log" | cut -d: -f2 > "$OUT/timestamps.txt"

n_frames=$(find "$OUT" -name 'frame-*.jpg' | wc -l | tr -d ' ')
n_times=$(wc -l < "$OUT/timestamps.txt" | tr -d ' ')
echo "frames: ${n_frames}  timestamps: ${n_times}  dossier: ${OUT}"
[ "$n_frames" = "$n_times" ] || echo "ATTENTION: nombre de frames et d'horodatages différent" >&2
