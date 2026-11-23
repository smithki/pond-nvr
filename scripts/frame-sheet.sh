#!/bin/zsh
# A contact sheet of the frames scripts/motion-capture.sh took, between two times, row by row; prints which tile is
# which time, so a frame found wrong can be opened on its own. Needs ffmpeg.
#
#   scripts/frame-sheet.sh DIR FROM TO OUT.jpg [--crop W:H:X:Y] [--columns N] [--every N] [--scale S]
#
#   DIR         a capture's folder (its frames are in DIR/frames)
#   FROM, TO    ms after the first frame; or FROM a change's name in the capture's report (tlponds.txt, …) (from 40 ms
#               before it) and TO ms after it
#   --crop      only this part of each frame, in the frame's pixels
#   --columns   default 5;  --every  every Nth frame (default 1);  --scale  default 0.5
set -eu

dir=${1:?usage: scripts/frame-sheet.sh DIR FROM TO OUT.jpg [--crop W:H:X:Y] [--columns N] [--every N] [--scale S]}
from=$2 to=$3 out=$4
shift 4
crop="" columns=5 every=1 scale=0.5
while (( $# )); do
    case "$1" in
        --crop) crop=$2; shift 2 ;;
        --columns) columns=$2; shift 2 ;;
        --every) every=$2; shift 2 ;;
        --scale) scale=$2; shift 2 ;;
        *) echo "unknown option $1" >&2; exit 2 ;;
    esac
done

frames=("$dir"/frames/f*.jpg(N))
(( ${#frames} )) || { echo "no frames in $dir/frames" >&2; exit 1; }
first=$((10#${${frames[1]:t}[2,-5]}))
if [[ "$from" == <-> ]]; then
    from=$((first + from)) to=$((first + to))
else
    # (A change by name: a step's report (tlponds.txt, tlback.txt…) writes "NAME @MS: ...", MS on the frames' own clock.)
    at=$(cat "$dir"/*.txt(N) | grep -F "$from @" | head -1 | sed -E 's/.*@([0-9]+):.*/\1/')
    [[ -n "$at" ]] || { echo "no change \"$from\" in $dir's reports" >&2; exit 1; }
    from=$((at - 40)) to=$((at + to))
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
i=0 n=0 legend=""
for f in $frames; do
    t=$((10#${${f:t}[2,-5]}))
    (( t < from || t > to )) && continue
    if (( i % every == 0 )); then
        ln -s "${f:A}" "$tmp/$(printf %05d $n).jpg"
        legend+="$n:$((t - from)) "
        n=$((n + 1))
    fi
    i=$((i + 1))
done
(( n )) || { echo "no frames between those times" >&2; exit 1; }
rows=$(( (n + columns - 1) / columns ))
filter="${crop:+crop=$crop,}scale=iw*$scale:ih*$scale,tile=${columns}x${rows}:padding=3:color=0x00FF00"
ffmpeg -hide_banner -loglevel error -y -framerate 30 -i "$tmp/%05d.jpg" -vf "$filter" -frames:v 1 -q:v 3 "$out"
echo "$out: $n tiles, ${columns}x$rows (tile:ms from the first) $legend"
