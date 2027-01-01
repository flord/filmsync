#!/bin/bash
# Runs the app against a simulated Bitwig at three frame rates at once. Bitwig is not needed.
cd "$(dirname "$0")/.."
# Each window gets its own place: macOS may not draw a film that opens completely covered.
one() { # port fps numeric-fps left bottom
  local clip="build/clip-$2.mp4" out="build/sim-$2"; [ -f "$clip" ] || tools/make_clip.sh "$clip" 70 "$3"
  FILMSYNC_LOG="$PWD/$out.jsonl" FILMSYNC_PORT=$1 build/FilmSync.app/Contents/MacOS/FilmSync -delayMs 0 -volume 0 \
    -floating YES "-NSWindow Frame Film" "$4 $5 440 318 0 0 1470 923" > "$out.log" 2>&1 &
  local app=$!
  python3 tools/fake_bitwig.py "$1" "$clip" "$out.truth" > "$out.txt"; kill $app; wait $app 2>/dev/null
  { echo "== $2 fps"; python3 tools/sync_report.py "$out.jsonl" "$(python3 -c "print($3)")" "$out.truth"; } >> "$out.txt"
}
place=$(defaults read local.filmsync.player "NSWindow Frame Film" 2>/dev/null)  # your window's
one 47801 24 24 10 560 & one 47802 25 25 460 560 & one 47803 29.97 30000/1001 10 220 & wait
[ -n "$place" ] && defaults write local.filmsync.player "NSWindow Frame Film" -string "$place"
cat build/sim-24.txt build/sim-25.txt build/sim-29.97.txt
