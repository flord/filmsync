#!/bin/bash
# Test film: running time, a white flash and a click on every whole second, and the frame number as
# a barcode along the bottom edge (12 blocks, least significant bit first).
set -euo pipefail
OUT="${1:?output .mp4}"; SECONDS_LONG="${2:-70}"; FPS="${3:-24}"
BARS="drawbox=x=0:y=680:w=1280:h=40:color=black:t=fill"
for bit in $(seq 0 11); do
  BARS="$BARS,drawbox=x=$((bit * 80)):y=680:w=80:h=40:color=white:t=fill:enable='bitand(n,$((1 << bit)))'"
done
ffmpeg -v error -y \
  -f lavfi -i "testsrc=size=1280x720:rate=$FPS:decimals=3:duration=$SECONDS_LONG,drawbox=x=0:y=0:w=300:h=300:color=white:t=fill:enable='lt(mod(t+0.001,1),0.08)',$BARS" \
  -f lavfi -i "aevalsrc='if(lt(mod(t,1),0.01),0.6*sin(2*PI*1000*t),0)':s=48000:d=$SECONDS_LONG" \
  -c:v h264_videotoolbox -b:v 8M -g 48 -pix_fmt yuv420p -c:a aac -b:a 192k -movflags +faststart "$OUT"
