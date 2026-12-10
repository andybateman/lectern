#!/usr/bin/env bash
# Renders the app icon set and the in-app logo from Lectern/icon.svg.
# Needs rsvg-convert (brew install librsvg).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MASTER="$ROOT/Lectern/icon.svg"
ICONS="$ROOT/Lectern/Assets.xcassets/AppIcon.appiconset"
LOGO="$ROOT/Lectern/Assets.xcassets/LecternLogo.imageset"

SQUARE="$(mktemp -t lectern-logo)"
trap 'rm -f "$SQUARE"' EXIT

# Every size is the master as drawn.
render() { # pixels, file name
  rsvg-convert -w "$1" -h "$1" "$MASTER" -o "$ICONS/$2.png"
}
for size in 16 32 128 256 512; do
  render "$size" "icon_${size}x${size}"
  render "$((size * 2))" "icon_${size}x${size}@2x"
done

# The logo inside the app is the tile alone, without the margin and shadow
# around it.
sed -e 's/viewBox="0 0 1024 1024"/viewBox="100 100 824 824"/' -e 's/ filter="url(#shadow)"//' "$MASTER" > "$SQUARE"

rsvg-convert -w 128 -h 128 "$SQUARE" -o "$LOGO/logo.png"
rsvg-convert -w 256 -h 256 "$SQUARE" -o "$LOGO/logo@2x.png"
rsvg-convert -w 384 -h 384 "$SQUARE" -o "$LOGO/logo@3x.png"
