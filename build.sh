#!/bin/bash
# Usage: ./build.sh extension|app|all|test|install
set -euo pipefail
cd "$(dirname "$0")"
API="${API:-$PWD/.tools/api/extension-api-18.jar}"
JDK="${JDK:-$PWD/.tools/jdk/Contents/Home}"
EXT_DIR="${EXT_DIR:-$HOME/Documents/Bitwig Studio/Extensions}"

extension() {
  rm -rf build/ext && mkdir -p build/ext
  "$JDK/bin/javac" --release 17 -Xlint:all,-classfile,-serial -cp "$API" \
    -d build/ext extension/src/com/filmsync/*.java
  cp -R extension/resources/META-INF build/ext/
  "$JDK/bin/jar" --create --file build/FilmSync.bwextension -C build/ext .
  echo "built build/FilmSync.bwextension"
}

tests() {
  rm -rf build/exttest && mkdir -p build/exttest
  "$JDK/bin/javac" --release 17 -cp build/ext -d build/exttest extension/test/com/filmsync/*.java
  for t in BridgeTest SeekSolverTest; do "$JDK/bin/java" -cp build/ext:build/exttest "com.filmsync.$t" & done; wait
  [ -f build/clip-24.mp4 ] || tools/make_clip.sh build/clip-24.mp4 70 24
  (cd app && swift test 2>&1 | grep -E "✘|error:|Test run with")
}

app() {
  (cd app && swift build -c release)
  local out=build/FilmSync.app
  rm -rf "$out" && mkdir -p "$out/Contents/MacOS"
  cp "$(cd app && swift build -c release --show-bin-path)/FilmSync" "$out/Contents/MacOS/FilmSync"
  cp app/Info.plist "$out/Contents/Info.plist"
  codesign --force --sign - "$out" 2>/dev/null
  echo "built $out"
}

install() {
  cp build/FilmSync.bwextension "$EXT_DIR/FilmSync.bwextension"
  echo "installed in $EXT_DIR"
}

case "${1:-all}" in
  extension) extension ;;
  app) app ;;
  all) extension; app ;;
  install) install ;;
  test) extension; tests ;;
  *) echo "unknown target $1"; exit 2 ;;
esac
