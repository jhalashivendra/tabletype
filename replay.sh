#!/bin/zsh
set -eu
root="${0:A:h}"
case "${1:-}" in
  ""|--help|-h)
    cat <<'HELP'
Run from the TableType folder
  ./replay.sh path/to/video.mp4 [--rotate left|right|180] [--reference 'text']
  ./replay.sh --landmarks points.csv --times times.txt [--impacts impacts.txt] [--size 1280x720]

Either mode accepts --sensitivity 0.0...1.0, --reference 'text', and --trace.
Start clips with the setup phrase "hey, how are you?" and exclude it from
the reference. For older clips without setup, use --seed-only to freeze the
initial hand estimate. This option exists only in the replay tool.
Use a short local clip. Results go only to the terminal. No devices open.
Landmarks use one row per frame, starting with a zero-based frame index,
then groups of hand,finger,x,y,baseX,baseY,confidence and optionally
dipX,dipY,pipX,pipY (negative for missing joints). Times are in seconds.
HELP
    exit 0 ;;
esac
scratch="$(mktemp -d "${TMPDIR:-/tmp}/tabletype-replay.XXXXXX")"
trap 'rm -f -- "$scratch/replay"; rmdir "$scratch"' EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -O -whole-module-optimization \
    -module-cache-path "$root/build/module-cache" \
    "$root"/Sources/{Keyboard,AutoLayout,PhraseFit,Prediction,Intent,Motion,TimedMotion,Impact,Output,Camera,Controller}.swift \
    "$root/Tests/TypingReplay.swift" -o "$scratch/replay"
"$scratch/replay" "$root/Resources" "$@"
