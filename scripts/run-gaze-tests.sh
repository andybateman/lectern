#!/usr/bin/env bash
# Eye contact tests that need OpenCV (scripts/build-opencv.sh) but no model weights.
# Pass a built Lectern.app to check that no weights were packaged with it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ -f "$ROOT/Vendor/OpenCV/lib/libopencv_core.a" ]] || { echo "Run scripts/build-opencv.sh first" >&2; exit 1; }
WORK="$(mktemp -d "${TMPDIR:-/tmp}/lectern-gaze-tests.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
source "$ROOT/scripts/gaze-build-flags.sh"
GAZE="$ROOT/Lectern/Recording/Gaze"

xcrun clang++ "${GAZE_CLANG_FLAGS[@]}" -c "$GAZE/Native/LGFramePipeline.mm" -o "$WORK/pipeline.o"

# Locked Gaze's pipeline tests, as upstream compiles them (no default actor isolation).
xcrun swiftc -target arm64-apple-macos14.1 -swift-version 5 \
  -import-objc-header "$GAZE/Native/LGFramePipeline.h" \
  "$ROOT/Tests/GazeNativeTests/main.swift" "$WORK/pipeline.o" "${GAZE_LINK_FLAGS[@]}" -o "$WORK/native-tests"
"$WORK/native-tests"

# Lectern's own: the measure method returns the angles with no decoder, and the export is unchanged.
xcrun swiftc -target arm64-apple-macos14.1 -swift-version 5 \
  -import-objc-header "$GAZE/Native/LGFramePipeline.h" \
  "$ROOT/Tests/GazeMeasureTests/main.swift" "$WORK/pipeline.o" "${GAZE_LINK_FLAGS[@]}" -o "$WORK/measure-tests"
"$WORK/measure-tests"

xcrun swiftc "${GAZE_SWIFT_FLAGS[@]}" \
  "$GAZE/GazeAvailability.swift" "$GAZE/GazeError.swift" "$GAZE/LandmarkHead.swift" \
  "$GAZE/ModelStore.swift" "$GAZE/GazeFrameFilter.swift" \
  "$ROOT/Tests/GazeFilterTests/main.swift" "$WORK/pipeline.o" "${GAZE_LINK_FLAGS[@]}" -o "$WORK/filter-tests"
"$WORK/filter-tests"

# Weights guard: no model weights in git, nor in the app if one was given.
pattern='\.mlmodelc(/|$)|\.mlpackage(/|$)|(^|/)weight\.bin$|(^|/)landmarks\.head\.json$'
if git -C "$ROOT" ls-files | grep -E "$pattern"; then
  echo "FAIL: model weights are tracked by git" >&2
  exit 1
fi
if [[ $# -gt 0 ]]; then
  [[ -d "$1" ]] || { echo "No app at $1" >&2; exit 1; }
  if (cd "$1" && find . | grep -E "$pattern"); then
    echo "FAIL: model weights are inside $1" >&2
    exit 1
  fi
fi
echo "PASS: no model weights in git${1:+ or in $1}"
echo "PASS gaze tests"
