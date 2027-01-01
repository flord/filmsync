#!/bin/bash
# The real app following real Bitwig. Open build/FilmSyncTempoTest.dawproject in Bitwig first.
cd "$(dirname "$0")/.."
out="build/real${1:+-$1}"
FILMSYNC_LOG="$PWD/$out.jsonl" build/FilmSync.app/Contents/MacOS/FilmSync -delayMs 0 -volume 0 -floating YES > "$out.log" 2>&1 & app=$!
sleep 1.5; python3 tools/measure_bitwig.py build/clip-24.mp4 "$out.truth" $1
kill $app; wait $app 2>/dev/null
python3 tools/sync_report.py "$out.jsonl" 24 "$out.truth"
