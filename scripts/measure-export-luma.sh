#!/usr/bin/env bash
# Mean luma (YAVG, 8-bit video range) of a recording and its export, and the difference.
# Both files must hold the same frames, so export with no cuts. Needs ffmpeg.
# A colour-correct export is within 0.5 of its source.
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <source> <export>" >&2
  exit 2
fi

# Prints "<mean luma> <frame count>".
measure() {
  ffmpeg -nostdin -v error -i "$1" -map 0:v:0 \
    -vf "signalstats,metadata=print:key=lavfi.signalstats.YAVG:file=-" \
    -fps_mode passthrough -enc_time_base 1:90000 -f null - \
    | awk -F= '/YAVG/ {sum += $2; n++} END {if (!n) exit 1; printf "%.2f %d\n", sum / n, n}'
}

source_result="$(measure "$1")"
export_result="$(measure "$2")"
read -r source_luma source_frames <<< "$source_result"
read -r export_luma export_frames <<< "$export_result"

echo "source: $source_luma ($source_frames frames)"
echo "export: $export_luma ($export_frames frames)"
awk -v s="$source_luma" -v e="$export_luma" 'BEGIN {printf "difference: %+.2f\n", e - s}'
