#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT="${TMPDIR:-/tmp}/lectern-recording-core-tests-$(printf %s "$ROOT" | shasum | cut -c1-8)"
PREFERENCES="$HOME/Library/Preferences"

# The core tests keep their settings suites in the temporary folder. Runs of
# earlier builds (and runs that were killed) left files in ~/Library/Preferences:
# the ones whose names start with a test-suite prefix below are taken away when
# this script ends, also if the tests fail. Nothing else there is touched, and
# no name of the app's own settings (com.andybateman.lectern*) matches.
trap 'remove_test_preferences' EXIT

remove_test_preferences() {
  if [[ -d "$PREFERENCES" ]]; then
    find "$PREFERENCES" -maxdepth 1 -type f \
      \( -name 'LecternRecordingPixelFormatPolicyTests*.plist' \
         -o -name 'LecternCaptionEngine-*.plist' \) \
      -exec rm -f -- {} +
  fi
}

SOURCES=()
while IFS= read -r source || [[ -n "$source" ]]; do
  [[ -n "$source" ]] && SOURCES+=("$ROOT/$source")
done < "$ROOT/scripts/recording-core-sources.txt"

xcrun swiftc \
  "${SOURCES[@]}" \
  "$ROOT"/Tests/RecordingCoreTests/*.swift \
  -o "$OUTPUT"

"$OUTPUT"
