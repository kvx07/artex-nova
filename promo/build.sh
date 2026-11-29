#!/usr/bin/env bash
# Rebuild the ARTEX Nova promo: render film.html frame by frame, encode, lay the soundtrack.
#   ./build.sh [music.wav]      default soundtrack: /tmp/nova-promo/audio/ref_music.wav
set -euo pipefail
cd "$(dirname "$0")"
PY=~/micromamba/envs/render/bin/python
FRAMES=/tmp/nova-promo/frames
MUSIC=${1:-/tmp/nova-promo/audio/ref_music.wav}

$PY render.py frames "$FRAMES" --fps 30 --workers 6
frames2mp4 "$FRAMES" -o out/nova-promo-silent.mp4 --fps 30 --crf 16
ffmpeg -v error -y -i out/nova-promo-silent.mp4 -i "$MUSIC" \
  -map 0:v -map 1:a -c:v copy -c:a aac -b:a 256k -af "afade=t=out:st=61.2:d=0.8" -shortest \
  -movflags +faststart out/nova-promo.mp4
echo "→ out/nova-promo.mp4"
