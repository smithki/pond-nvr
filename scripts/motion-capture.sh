#!/bin/zsh
# Every frame of a move, as shown: runs one of the demo's snapshot steps (Snapshots.swift) and captures its window
# at up to 60 frames a second (scripts/capture-frames.swift), for the frames scripts/motion-check.sh's ten a second
# skip: a part a frame early, a row a frame under another. Then scripts/frame-sheet.sh lays out the ones round a
# change. Needs the demo app (make app APP="dist/demo/Pond NVR.app") and screen-recording permission for the terminal.
#
#   scripts/motion-capture.sh STEP SECONDS [--out DIR] [--fps N] [--scale S] [--width POINTS] [--scenario NAME]
#                             [--env NAME=VALUE]...
#
#   SECONDS     how long to capture, from the window's showing
#   --out       where the frames (DIR/frames) and the step's reports go (default dist/checks/STEP-frames)
#   --fps       default 60
#   --scale     default 1; 0.5 for a long run's disk
#   --width     wait for the window to be this wide first (a step sizes its window as it begins)
#
# A 60 fps capture costs the app a little: judge timings from scripts/timing-compare.sh, not from a capture's run.
set -eu
cd "$(dirname "$0")/.."

step=${1:?usage: scripts/motion-capture.sh STEP SECONDS [--out DIR] [--fps N] [--scale S] [--width POINTS] [--scenario NAME] [--env NAME=VALUE]...}
seconds=${2:?how many seconds to capture}
shift 2
out="dist/checks/$step-frames" fps=60 scale=1 width=0 scenario=home envs=()
while (( $# )); do
    case "$1" in
        --out) out=$2; shift 2 ;;
        --fps) fps=$2; shift 2 ;;
        --scale) scale=$2; shift 2 ;;
        --width) width=$2; shift 2 ;;
        --scenario) scenario=$2; shift 2 ;;
        --env) envs+=(--env "$2"); shift 2 ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done

app="dist/demo/Pond NVR.app"
[[ -d "$app" ]] || { echo "no demo app: make app APP=\"$app\"" >&2; exit 1; }
# (Only the demo's: the bracket keeps the pattern from matching this shell's own command line.)
quit() { pkill -f "^$PWD/dist/demo/Pond NVR.app/Contents/MacOS/PondAp[p]" || true; }
mkdir -p dist/tools
[[ dist/tools/window-id -nt scripts/window-id.swift ]] || swiftc -O -o dist/tools/window-id scripts/window-id.swift
[[ dist/tools/capture-frames -nt scripts/capture-frames.swift ]] ||
    swiftc -O -o dist/tools/capture-frames scripts/capture-frames.swift
rm -rf "$out"
mkdir -p "$out/frames"

quit
sleep 2
open -n -W --env POND_SNAPSHOTS="$PWD/$out" --env POND_SNAPSHOTS_ONLY="$step" "${envs[@]}" "$app" \
    --args --demo "$scenario" &
opened=$!

pid="" window="" tries=0
while [[ -z "$window" ]] && (( tries < 300 )); do
    sleep 0.1
    tries=$((tries + 1))
    pid=$(pgrep -f "^$PWD/dist/demo/Pond NVR.app/Contents/MacOS/PondAp[p]" | head -1 || true)
    [[ -n "$pid" ]] && window=$(dist/tools/window-id "$pid" || true)
done
[[ -n "$window" ]] || { echo "the demo's window didn't show" >&2; quit; exit 1; }

dist/tools/capture-frames "$window" "$out/frames" "$seconds" "$fps" "$scale" "$width" &
captured=$!
wait $opened || true
wait $captured || true
quit

echo "frames: $(ls "$out/frames" | wc -l | tr -d ' ') in $out/frames"
for report in "$out"/*.txt(N); do echo "== $report"; cat "$report"; done
