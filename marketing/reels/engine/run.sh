#!/usr/bin/env bash
# Batch steps for engine reels. Run from marketing/reels. MOTION_REEL = the motion-reel skill folder.
#   engine/run.sh build   <episode.json...>        build EN + RU film folders
#   engine/run.sh contact <build/dir...>           contact sheets (9:16) -> out/build/<dir>/
#   engine/run.sh final   <build/dir...>           video + SFX + mix (-14 LUFS) -> out/build/<dir>/final.mp4
set -euo pipefail
: "${MOTION_REEL:?set MOTION_REEL to the motion-reel skill folder}"
step=$1; shift
for x in "$@"; do
  case $step in
    build)   node engine/build.mjs "$x" ;;
    contact) node "$MOTION_REEL/scripts/render.mjs" --film "${x%/}" --format 9x16 --contact | tail -1 ;;
    final)
      f=${x%/}
      node "$MOTION_REEL/scripts/render.mjs" --film "$f" --format 9x16 --video-only | tail -1
      node "$MOTION_REEL/scripts/sfx.mjs" "$f" | tail -1
      node "$MOTION_REEL/scripts/mix.mjs" "$f" | tail -2 ;;
    *) echo "unknown step $step"; exit 1 ;;
  esac
done
