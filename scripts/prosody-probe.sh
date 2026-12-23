#!/usr/bin/env bash
# Runs the app's own pitch tracker, level track and voice measures on one audio
# or movie file, without launching Lectern. Builds the probe the first time, and
# again when a source file changes.
#
#   scripts/prosody-probe.sh <file> [--words words.json] [--json out.json] \
#                                   [--tracks out.csv] [--band semitones]
#
# Prints, for each sentence end, the time, how it ended (fall, level, rise or
# unclear) and the change in semitones, then the take's pitch spread, level
# spread, trailing off and drift. Tests/ProsodyProbe/main.swift says what each
# option does. A developer tool: it keeps nothing and sends nothing anywhere.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT="${TMPDIR:-/tmp}/lectern-prosody-probe-$(printf %s "$ROOT" | shasum | cut -c1-8)"

SOURCES=()
while IFS= read -r source || [[ -n "$source" ]]; do
  [[ -n "$source" ]] && SOURCES+=("$ROOT/$source")
done < "$ROOT/scripts/recording-core-sources.txt"
SOURCES+=("$ROOT/Tests/ProsodyProbe/main.swift")

if [[ ! -x "$OUTPUT" ]] || [[ -n "$(find "$ROOT/Lectern" "$ROOT/Tests/ProsodyProbe" "$ROOT/scripts/recording-core-sources.txt" -newer "$OUTPUT" -name '*.swift' -o -newer "$OUTPUT" -name 'recording-core-sources.txt' 2>/dev/null | head -1)" ]]; then
  echo "prosody-probe: building..." >&2
  xcrun swiftc -O -suppress-warnings "${SOURCES[@]}" -o "$OUTPUT"
fi

exec "$OUTPUT" "$@"
