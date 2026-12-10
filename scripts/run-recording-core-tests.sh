#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT="${TMPDIR:-/tmp}/lectern-recording-core-tests-$(printf %s "$ROOT" | shasum | cut -c1-8)"
PREFERENCES="$HOME/Library/Preferences"

# A test that makes a settings suite leaves its file in ~/Library/Preferences,
# whatever it does to the suite afterwards. The files this run made or wrote
# again (some have fixed names) are taken away when it ends, also if the tests
# fail. Files that were there before it started and were not written to are
# never touched.
started="$(mktemp "${TMPDIR:-/tmp}/lectern-prefs-started.XXXXXX")"
trap 'remove_test_preferences' EXIT

remove_test_preferences() {
  if [[ -d "$PREFERENCES" ]]; then
    find "$PREFERENCES" -maxdepth 1 -type f -newer "$started" \
      \( -name 'LecternRecordingPixelFormatPolicyTests*.plist' \
         -o -name 'LecternCaptionEngine-*.plist' \) \
      -exec rm -f -- {} +
  fi
  rm -f -- "$started"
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
