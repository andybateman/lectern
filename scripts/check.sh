#!/usr/bin/env bash
# The check every build has to pass: lint, format, compiler warnings, static
# analysis and tests. Findings already recorded in scripts/baselines/ are let
# through, so only new ones fail.
#
#   scripts/check.sh                      run everything
#   scripts/check.sh --update-baselines   accept the findings of today's code
#
# Needs: brew install swiftlint swiftformat, scripts/fetch-vendor.sh and
# scripts/build-opencv.sh run once.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$ROOT" || exit 1
BASELINES=scripts/baselines
UPDATE=0
case "${1:-}" in
  "") ;;
  --update-baselines) UPDATE=1 ;;
  *) echo "usage: scripts/check.sh [--update-baselines]" >&2; exit 2 ;;
esac

die() { echo "check: $*" >&2; exit 2; }
for tool in swiftlint swiftformat xcodebuild; do
  command -v "$tool" >/dev/null || die "$tool is missing (brew install swiftlint swiftformat)"
done
scripts/fetch-vendor.sh --check > /dev/null || die "Vendor/ is incomplete or does not match (scripts/fetch-vendor.sh)"
[[ -f Vendor/OpenCV/lib/libopencv_core.a ]] || die "OpenCV is not built (scripts/build-opencv.sh)"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/lectern-check.XXXXXX")" || die "no temporary folder"
FAILED=()

step() { printf '\n== %s\n' "$1"; }
fail() { FAILED+=("$1"); echo "FAIL: $1"; }

# Turns paths under the repository into relative ones, however they were written.
relative() { sed -e "s|$ROOT/||g" -e "s|${ROOT#/private}/||g"; }

# ratchet <name> <findings, one "file: message" per line> <baseline>
# A baseline line is "count<tab>file: message". Line numbers are left out, so
# moving code about within a file changes nothing.
ratchet() {
  local name="$1" found="$2" baseline="$3" counted="$WORK/$1.count" new="$WORK/$1.new"
  LC_ALL=C sort "$found" | LC_ALL=C uniq -c | sed -E $'s/^ *([0-9]+) /\\1\t/' > "$counted"
  local total accepted
  total=$(awk -F'\t' '{ n += $1 } END { print n + 0 }' "$counted")
  if ((UPDATE)); then
    cp "$counted" "$baseline"
    echo "recorded $total in $baseline"
    return
  fi
  [[ -f "$baseline" ]] || { fail "$name: no baseline at $baseline"; return; }
  accepted=$(awk -F'\t' '{ n += $1 } END { print n + 0 }' "$baseline")
  awk -F'\t' 'FILENAME == ARGV[1] { was[$2] = $1; next }
              $1 > was[$2] + 0 { printf "  %s (%d, was %d)\n", $2, $1, was[$2] }' \
    "$baseline" "$counted" > "$new"
  echo "$total found, $accepted in the baseline"
  if [[ -s "$new" ]]; then
    cat "$new"
    fail "new $name findings"
  fi
}

# SwiftLint's own --baseline matches nothing when the checkout is reached through
# a symlink, such as /tmp, so it is counted like the rest.
step "SwiftLint $(swiftlint version)"
swiftlint lint --no-cache --quiet > "$WORK/swiftlint.log" 2>&1
status=$?
# 2 means there are errors among the findings. Anything but that or 0 is the tool itself failing.
if ((status != 0 && status != 2)); then
  cat "$WORK/swiftlint.log"
  fail "SwiftLint did not run"
else
  relative < "$WORK/swiftlint.log" \
    | sed -nE 's/^([^:]+):[0-9]+:[0-9]+: (warning|error): .*\(([a-z0-9_]+)\)$/\1: \3/p' > "$WORK/lint.found"
  ratchet lint "$WORK/lint.found" "$BASELINES/swiftlint.txt"
fi

step "SwiftFormat $(swiftformat --version)"
swiftformat Lectern Tests --lint --cache ignore > "$WORK/swiftformat.log" 2>&1
status=$?
# 1 means there are findings. Anything else is the tool itself failing.
if ((status > 1)); then
  cat "$WORK/swiftformat.log"
  fail "SwiftFormat did not run"
else
  relative < "$WORK/swiftformat.log" \
    | sed -nE 's/^([^:]+):[0-9]+:[0-9]+: (warning|error): \(([A-Za-z]+)\).*/\1: \3/p' > "$WORK/format.found"
  ratchet format "$WORK/format.found" "$BASELINES/swiftformat.txt"
fi

# A clean build every time: an incremental one does not repeat its warnings.
xcode() {
  xcodebuild -project Lectern.xcodeproj -scheme Lectern -configuration Debug \
    -destination 'platform=macOS,arch=arm64' ARCHS=arm64 -derivedDataPath "$WORK/$1" "$2" \
    < /dev/null > "$WORK/$2.log" 2>&1
}

step "Build and compiler warnings (Debug, arm64)"
BUILT=0
if xcode dd-build build; then
  BUILT=1
  # Vendor/ headers are not ours to fix.
  grep -E '^(/[^:]+:[0-9]+:[0-9]+: warning:|(ld: )?warning:)' "$WORK/build.log" | relative \
    | grep -v '^Vendor/' | LC_ALL=C sort -u \
    | sed -E 's/^([^:]+):[0-9]+:[0-9]+: warning:/\1:/' > "$WORK/warnings.found"
  if ((UPDATE)); then
    ratchet warning "$WORK/warnings.found" "$BASELINES/warnings.txt"
  else
    # Xcode 27 ends a warning with its diagnostic group, such as
    # " [#DeprecatedDeclaration]", and Xcode 26 does not, so the same warning
    # would not match its baseline line as text. The tag is taken off both sides
    # to compare; warnings.txt is left as recorded. Xcode 26 also reports two
    # Sendable warnings in CameraOnlyMovieWriter.swift that Xcode 27 does not:
    # they are in warnings.xcode26.txt, accepted only when Xcode's major version
    # is 26. Any other new warning still fails.
    strip_tag() { sed -E 's/ \[#[A-Za-z0-9_-]+\]$//'; }
    xcode_major="$(xcodebuild -version | sed -nE 's/^Xcode ([0-9]+).*/\1/p' | head -1)"
    cp "$BASELINES/warnings.txt" "$WORK/warnings.accepted"
    if [[ "$xcode_major" == 26 ]]; then cat "$BASELINES/warnings.xcode26.txt" >> "$WORK/warnings.accepted"; fi
    strip_tag < "$WORK/warnings.accepted" \
      | awk -F'\t' '{ n[$2] += $1 } END { for (k in n) printf "%d\t%s\n", n[k], k }' \
      | LC_ALL=C sort > "$WORK/warnings.baseline.cmp"
    strip_tag < "$WORK/warnings.found" > "$WORK/warnings.found.cmp"
    ratchet warning "$WORK/warnings.found.cmp" "$WORK/warnings.baseline.cmp"
  fi
else
  grep -E 'error:' "$WORK/build.log" | relative | LC_ALL=C sort -u | head -20
  fail "build"
fi

step "Static analysis"
# Xcode's analyser covers the C family only. Swift warnings are counted above.
if xcode dd-analyze analyze; then
  grep -E '^/[^:]+\.(c|cc|cpp|h|hpp|m|mm):[0-9]+:[0-9]+: warning:' "$WORK/analyze.log" | relative \
    | grep -v '^Vendor/' | LC_ALL=C sort -u > "$WORK/analyze.found"
  if [[ -s "$WORK/analyze.found" ]]; then
    cat "$WORK/analyze.found"
    fail "analyser warnings"
  else
    echo "no analyser warnings"
  fi
else
  grep -E 'error:' "$WORK/analyze.log" | relative | LC_ALL=C sort -u | head -20
  fail "analyze"
fi

step "Core tests"
if scripts/run-recording-core-tests.sh < /dev/null > "$WORK/core.log" 2>&1; then
  tail -1 "$WORK/core.log"
else
  tail -20 "$WORK/core.log"
  fail "core tests"
fi

step "Gaze tests"
APP=()
((BUILT)) && APP=("$WORK/dd-build/Build/Products/Debug/Lectern.app")
if scripts/run-gaze-tests.sh ${APP[@]+"${APP[@]}"} < /dev/null > "$WORK/gaze.log" 2>&1; then
  tail -1 "$WORK/gaze.log"
else
  tail -20 "$WORK/gaze.log"
  fail "gaze tests"
fi

echo
rm -rf "$WORK"/dd-*
if ((${#FAILED[@]})); then
  echo "check failed: $(IFS=';'; echo "${FAILED[*]}")"
  echo "logs: $WORK"
  exit 1
fi
rm -rf "$WORK"
((UPDATE)) && echo "check passed and baselines recorded; review the diff of $BASELINES" || echo "check passed"
