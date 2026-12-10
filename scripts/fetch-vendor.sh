#!/usr/bin/env bash
# Downloads the large files Lectern builds with and puts them under Vendor/,
# which Git ignores:
#
#   * the built-in speech model (Streaming Paraformer, int8), 238 MB, from
#     Hugging Face at a fixed revision;
#   * the sherpa-onnx static library and headers, and the sherpa-onnx shared
#     libraries, from the sherpa-onnx v1.13.2 release on GitHub;
#   * ONNX Runtime 1.24.4 (arm64) from Microsoft's release on GitHub. It is
#     built for macOS 14.0 and later; the copy inside sherpa-onnx's own
#     archive asks for 15.5, which would stop the app starting on macOS 14.1
#     to 15.4.
#
# Every download is checked against a SHA-256 written below, and so is every
# file put in place. A file that does not match is never used. Run it once
# per checkout, before the first build; a second run only checks what is there.
#
#   scripts/fetch-vendor.sh           fetch what is missing or does not match
#   scripts/fetch-vendor.sh --check   only check; exit 1 if anything is missing
#   scripts/fetch-vendor.sh --force   fetch everything again
#
# To move to another release, change the revision, release and SHA-256 values
# here (shasum -a 256 on the downloads, or the digests GitHub shows for the
# release assets), then build and run scripts/check.sh.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
VENDOR="$ROOT/Vendor"
MODE=fetch
case "${1:-}" in
  "") ;;
  --check) MODE=check ;;
  --force) MODE=force ;;
  *) echo "usage: scripts/fetch-vendor.sh [--check | --force]" >&2; exit 2 ;;
esac

SHERPA_VERSION="1.13.2"
SHERPA_RELEASE="https://github.com/k2-fsa/sherpa-onnx/releases/download/v${SHERPA_VERSION}"
MODEL_NAME="sherpa-onnx-streaming-paraformer-bilingual-zh-en"
MODEL_REVISION="8e40c43232a1c5c66c82111efc5820d3accca11b"
MODEL_URL="https://huggingface.co/csukuangfj/${MODEL_NAME}/resolve/${MODEL_REVISION}"

XCFRAMEWORK_ARCHIVE="sherpa-onnx-v${SHERPA_VERSION}-macos-xcframework-static"
XCFRAMEWORK_SHA="8756afb64ef7a1d612040c323e6f2cf707f90e703395413c79c572e37eddd65e"
SHARED_ARCHIVE="sherpa-onnx-v${SHERPA_VERSION}-osx-universal2-shared-no-tts-lib"
SHARED_SHA="117150cf014ed913b1f5aee75eccfafa7957919b6efe8b9a3974bbcb5f7d6020"
ORT_VERSION="1.24.4"
ORT_URL="https://github.com/microsoft/onnxruntime/releases/download/v${ORT_VERSION}/onnxruntime-osx-arm64-${ORT_VERSION}.tgz"
ORT_SHA="93787795f47e1eee369182e43ed51b9e5da0878ab0346aecf4258979b8bba989"

# "sha256  path under Vendor/", for each group of files.
MODEL_FILES="
81a70226a8934e6ed92aa1d4fc486b428b5398e2f2619ed4897b7294cab90e9a  Models/${MODEL_NAME}/encoder.int8.onnx
f3cca9f77bb9d93c8fcbfb63ae617b6b1ee96818df3aa3b151c40658fe38594f  Models/${MODEL_NAME}/decoder.int8.onnx
59aba8873a2ed1e122c25fee421e25f283b63290efbde85c1f01a853d83cb6e6  Models/${MODEL_NAME}/tokens.txt
"
XCFRAMEWORK_FILES="
789acaf7864ac8784bfe62902545b2b9cc7751957d50b49c23ebf106a8e67a4d  SherpaOnnx/sherpa-onnx.xcframework/Info.plist
cd6f73e84bb78d5041a085fb388f43d6c66107e6f12e97a39cda6c7ce534b8a6  SherpaOnnx/sherpa-onnx.xcframework/macos-arm64_x86_64/libsherpa-onnx.a
437b1279047877167d8fadc74a60d47f3df514d703fdac1c1b6851da9bc2fdb4  SherpaOnnx/sherpa-onnx.xcframework/macos-arm64_x86_64/Headers/sherpa-onnx/c-api/c-api.h
431170d7c34bf154761f0d151984a3b8973342444d4f93c7037ea7405313aede  SherpaOnnx/sherpa-onnx.xcframework/macos-arm64_x86_64/Headers/sherpa-onnx/c-api/cxx-api.h
"
SHARED_FILES="
b7b0a34667834cb03a227d13130a08e990204fcc8dd9a5c9d532224266a18afd  SherpaOnnxShared/lib/libsherpa-onnx-c-api.dylib
f61c5a660e6dbb583e90c40b5d2acab36ed7961558e5c4c3d70362eeca5fcf9b  SherpaOnnxShared/lib/libsherpa-onnx-cxx-api.dylib
"
ORT_FILES="
872533f130f1839a5bc01788ddb4f75c83a189763441ba1178788ed965449289  SherpaOnnxShared/lib/libonnxruntime.1.24.4.dylib
872533f130f1839a5bc01788ddb4f75c83a189763441ba1178788ed965449289  SherpaOnnxShared/lib/libonnxruntime.dylib
"

die() { echo "fetch-vendor: $*" >&2; exit 1; }

sha_of() { /usr/bin/shasum -a 256 "$1" | cut -d' ' -f1; }

# group_ok "<manifest>": true when every file in it is there and matches.
group_ok() {
  local sha path
  while read -r sha path; do
    [[ -n "$sha" ]] || continue
    [[ -f "$VENDOR/$path" ]] || return 1
    [[ "$(sha_of "$VENDOR/$path")" == "$sha" ]] || return 1
  done <<< "$1"
  return 0
}

# download <url> <destination> <sha256>: the file only arrives if it matches.
download() {
  local url="$1" destination="$2" expected="$3" part="$2.part"
  mkdir -p "$(dirname "$destination")"
  echo "  fetching $url"
  /usr/bin/curl --fail --location --silent --show-error --retry 3 --output "$part" "$url" \
    || { rm -f "$part"; die "could not download $url"; }
  local actual
  actual="$(sha_of "$part")"
  if [[ "$actual" != "$expected" ]]; then
    rm -f "$part"
    die "$url has SHA-256 $actual, expected $expected. Nothing was installed from it."
  fi
  mv "$part" "$destination"
}

WORK=""
cleanup() { [[ -z "$WORK" ]] || rm -rf "$WORK"; }
trap cleanup EXIT

# archive_group <archive name> <sha256> <folder inside Vendor/> <folder inside the archive> <manifest>
# Puts each file of the manifest in place from the archive, and nothing else.
archive_group() {
  local archive="$1" archive_sha="$2" target="$3" inside="$4" manifest="$5"
  [[ -n "$WORK" ]] || WORK="$(mktemp -d "${TMPDIR:-/tmp}/lectern-vendor.XXXXXX")"
  download "$SHERPA_RELEASE/$archive.tar.bz2" "$WORK/$archive.tar.bz2" "$archive_sha"
  mkdir -p "$WORK/$archive"
  /usr/bin/tar -xjf "$WORK/$archive.tar.bz2" -C "$WORK/$archive" --strip-components=1
  local sha path
  while read -r sha path; do
    [[ -n "$sha" ]] || continue
    mkdir -p "$(dirname "$VENDOR/$path")"
    cp "$WORK/$archive/$inside/${path#"$target"/}" "$VENDOR/$path"
  done <<< "$manifest"
  group_ok "$manifest" || die "$archive did not unpack to the files expected under Vendor/$target"
}

# ONNX Runtime comes from Microsoft's release, which is built for macOS 14.0
# and later. The two names are the same file, as in sherpa-onnx's archives.
fetch_onnxruntime() {
  local name="onnxruntime-osx-arm64-${ORT_VERSION}"
  [[ -n "$WORK" ]] || WORK="$(mktemp -d "${TMPDIR:-/tmp}/lectern-vendor.XXXXXX")"
  download "$ORT_URL" "$WORK/$name.tgz" "$ORT_SHA"
  mkdir -p "$WORK/$name"
  /usr/bin/tar -xzf "$WORK/$name.tgz" -C "$WORK/$name" --strip-components=1
  mkdir -p "$VENDOR/SherpaOnnxShared/lib"
  cp "$WORK/$name/lib/libonnxruntime.${ORT_VERSION}.dylib" "$VENDOR/SherpaOnnxShared/lib/libonnxruntime.${ORT_VERSION}.dylib"
  cp "$WORK/$name/lib/libonnxruntime.${ORT_VERSION}.dylib" "$VENDOR/SherpaOnnxShared/lib/libonnxruntime.dylib"
  group_ok "$ORT_FILES" || die "ONNX Runtime did not unpack to the files expected under Vendor/SherpaOnnxShared/lib"
}

step() {
  local name="$1" manifest="$2"
  shift 2
  if [[ "$MODE" != force ]] && group_ok "$manifest"; then
    echo "$name: in place and matching"
    return
  fi
  if [[ "$MODE" == check ]]; then
    echo "$name: missing or does not match (run scripts/fetch-vendor.sh)"
    MISSING=1
    return
  fi
  echo "$name:"
  "$@"
  echo "$name: done"
}

fetch_model() {
  local sha path
  while read -r sha path; do
    [[ -n "$sha" ]] || continue
    download "$MODEL_URL/$(basename "$path")" "$VENDOR/$path" "$sha"
  done <<< "$MODEL_FILES"
}

MISSING=0
step "Paraformer speech model (238 MB)" "$MODEL_FILES" fetch_model
step "sherpa-onnx static library and headers" "$XCFRAMEWORK_FILES" \
  archive_group "$XCFRAMEWORK_ARCHIVE" "$XCFRAMEWORK_SHA" SherpaOnnx/sherpa-onnx.xcframework sherpa-onnx.xcframework "$XCFRAMEWORK_FILES"
step "sherpa-onnx shared libraries" "$SHARED_FILES" \
  archive_group "$SHARED_ARCHIVE" "$SHARED_SHA" SherpaOnnxShared/lib lib "$SHARED_FILES"
step "ONNX Runtime ${ORT_VERSION} (macOS 14.0 and later)" "$ORT_FILES" fetch_onnxruntime

if [[ "$MODE" == check ]]; then
  exit "$MISSING"
fi
echo "Vendor/ is ready."
