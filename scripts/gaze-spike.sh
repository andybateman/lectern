#!/usr/bin/env bash
# Eye contact spike on a real video, with the models of the installed Locked Gaze app.
# The models are read where they are and never copied.
#
#   scripts/gaze-spike.sh <video> <output directory> [max frames, 0 = all]
#
# Set SIGN_IDENTITY to sign the harness with the hardened runtime first, which checks that a
# signed, hardened process can load the other app's compiled models.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="/Applications/Locked Gaze.app"
MODELS="$APP/Contents/Resources/Models"
[[ $# -ge 2 ]] || { echo "usage: $0 <video> <output directory> [max frames]" >&2; exit 2; }
[[ -f "$ROOT/Vendor/OpenCV/lib/libopencv_core.a" ]] || { echo "Run scripts/build-opencv.sh first" >&2; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/lectern-gaze-spike.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
source "$ROOT/scripts/gaze-build-flags.sh"

xcrun clang++ "${GAZE_CLANG_FLAGS[@]}" -c "$ROOT/Lectern/Recording/Gaze/Native/LGFramePipeline.mm" -o "$WORK/pipeline.o"
xcrun swiftc "${GAZE_SWIFT_FLAGS[@]}" \
  "$ROOT/Lectern/Recording/Gaze/GazeError.swift" \
  "$ROOT/Lectern/Recording/Gaze/LandmarkHead.swift" \
  "$ROOT/Lectern/Recording/Gaze/ModelStore.swift" \
  "$ROOT/Tests/GazeSpike/main.swift" \
  "$WORK/pipeline.o" "${GAZE_LINK_FLAGS[@]}" -o "$WORK/gaze-spike"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp=none --options runtime \
    --entitlements "$ROOT/Lectern/Lectern.entitlements" "$WORK/gaze-spike"
  codesign -dv "$WORK/gaze-spike" 2>&1 | grep -E 'flags=|TeamIdentifier'
fi

touch "$WORK/marker"
"$WORK/gaze-spike" "$MODELS" "$1" "$2" "${3:-0}"
echo "files changed inside Locked Gaze during the run: $(find "$APP" -newer "$WORK/marker" | wc -l | tr -d ' ')"
