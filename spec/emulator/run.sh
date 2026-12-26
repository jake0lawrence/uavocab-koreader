#!/bin/sh
# Runs the plugin inside a desktop KOReader without opening a window (macOS or
# Linux emulator build). Needs the network: it asks the real uavocab.org.
# UAV_MODE=extra runs the PDF and cancel cases instead; start slow_server.py first.
# Usage: run.sh <path to KOReader's "koreader" directory> <output directory>
# Each run writes to a new folder inside the output directory, printed at the
# start, so an earlier run's settings and cards never carry over.
set -eu
APP=$(cd "$1" && pwd)
mkdir -p "$2"
OUT=$(mktemp -d "$(cd "$2" && pwd)/run.XXXXXX")
echo "Output: $OUT"
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT/home/plugins"
cp -R "$HERE/../../uavocab.koplugin" "$OUT/home/plugins/"
# not named *.koplugin in the repo, so no plugin installer picks it up
cp -R "$HERE/uavprobe" "$OUT/home/plugins/uavprobe.koplugin"
if [ "${UAV_MODE:-}" = "extra" ]; then
  BOOK="$OUT/probe.pdf"
  python3 "$HERE/make_pdf.py" "$BOOK"
else
  BOOK="$OUT/probe.epub"
  python3 "$HERE/make_book.py" "$BOOK"
fi
cd "$APP"
KO_HOME="$OUT/home" UAV_OUT="$OUT" SDL_VIDEODRIVER=dummy SDL_VIDEO_DRIVER=dummy \
  SDL_RENDER_DRIVER=software EMULATE_READER_W=600 EMULATE_READER_H=800 \
  perl -e 'alarm 240; exec @ARGV' ./luajit reader.lua "$BOOK" 2>&1 | tee "$OUT/koreader.log"
