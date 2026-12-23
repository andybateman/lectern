#!/usr/bin/env bash
# Signs, notarises and packages a Lectern build made on GitHub, then makes a
# DRAFT GitHub release. Run it on the Mac that holds the Developer ID
# certificate. GitHub never sees a signing secret: the .github/workflows/
# release.yml run builds the unsigned app and attests it, and this script
# checks that attestation before it signs anything.
#
#   scripts/sign-release.sh --tag v0.44 \
#       --identity "Developer ID Application: <name> (<team id>)" \
#       --team-id <team id> --notary-profile <keychain profile name>
#
#   scripts/sign-release.sh --run <run id> --expect-commit <full sha> \
#       --release-tag v0.44 --identity ... --team-id ... --notary-profile ...
#
# Nothing about you is written into this script: the signing identity, the team
# id and the notarytool profile name are passed in. It never reads, prints or
# stores a password, key or certificate; codesign and notarytool fetch those
# from your keychain themselves.
#
# Set up once, before the first run:
#   1. A "Developer ID Application" certificate with its private key in your
#      login keychain (Apple Developer > Certificates; the signing identity is
#      the certificate's full name, as codesign lists it).
#   2. Xcode or the command line tools (codesign, notarytool, stapler).
#   3. A notarytool keychain profile, made once with Apple's own prompts so that
#      the password goes into the keychain and not onto a command line:
#        xcrun notarytool store-credentials "<profile name>"
#      Give it your Apple ID, your team id and an app-specific password made at
#      account.apple.com, or use an App Store Connect API key (--key, --key-id,
#      --issuer). Pass the profile name here with --notary-profile.
#   4. gh, signed in as a user who can read this repository's Actions artifacts
#      and create releases (gh auth login).
#
# Steps, and where it stops:
#   1. Finds the release workflow run (from the tag, or --run) and checks it
#      succeeded and is the "Release build" workflow.
#   2. Works out the commit it must have built, by itself (the tag's commit, or
#      --expect-commit), and checks that commit is on main.
#   3. Downloads the unsigned zip, then verifies its GitHub build provenance
#      attestation against this repository, release.yml, that commit and the
#      right ref, and checks the SHA-256 file. Any mismatch stops it.
#      --verify-only stops here (and after step 4's entitlements check).
#   4. Unpacks it and checks the entitlements in the app are the ones in the
#      repository at that commit.
#   5. Signs inside out with Developer ID, the hardened runtime and a timestamp.
#   6. Notarises with your notarytool profile, staples the ticket, and checks
#      with codesign --verify --strict and spctl.
#   7. Packages a zip with its own SHA-256 file.
#   8. Creates a DRAFT release with both files. It never publishes.
#
# Work happens in a new folder under /private/var/tmp, outside iCloud. On
# success the folder is removed; on a failure it is kept and named so that you
# can look at the notarytool log.
set -euo pipefail

REPO=""
RUN_ID=""
TAG=""
EXPECT_COMMIT=""
RELEASE_TAG=""
IDENTITY=""
TEAM_ID=""
PROFILE=""
VERIFY_ONLY=0
KEEP=0

usage() {
  sed -n '2,/^set -euo/p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//' >&2
  exit 2
}
die() { echo "sign-release: $*" >&2; exit 1; }
say() { printf '\n== %s\n' "$*"; }

while (($#)); do
  case "$1" in
    --repo) REPO="${2:?}"; shift 2 ;;
    --run) RUN_ID="${2:?}"; shift 2 ;;
    --tag) TAG="${2:?}"; shift 2 ;;
    --expect-commit) EXPECT_COMMIT="${2:?}"; shift 2 ;;
    --release-tag) RELEASE_TAG="${2:?}"; shift 2 ;;
    --identity) IDENTITY="${2:?}"; shift 2 ;;
    --team-id) TEAM_ID="${2:?}"; shift 2 ;;
    --notary-profile) PROFILE="${2:?}"; shift 2 ;;
    --verify-only) VERIFY_ONLY=1; shift ;;
    --keep-work) KEEP=1; shift ;;
    -h|--help) usage ;;
    *) echo "sign-release: unknown option $1" >&2; usage ;;
  esac
done

# ---- Arguments ------------------------------------------------------------
if [[ -n "$TAG" && -n "$RUN_ID" ]]; then die "give --tag or --run, not both"; fi
if [[ -z "$TAG" && -z "$RUN_ID" ]]; then die "give --tag <tag> or --run <run id>"; fi
if [[ -n "$RUN_ID" ]]; then
  [[ "$RUN_ID" =~ ^[0-9]+$ ]] || die "--run takes a number"
  [[ "$EXPECT_COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "--run needs --expect-commit <full 40-character sha>, worked out by you and not read from the run"
  [[ -n "$RELEASE_TAG" ]] || die "--run needs --release-tag <name for the draft release>"
else
  [[ "$TAG" =~ ^v[0-9][A-Za-z0-9._-]*$ ]] || die "--tag should look like v0.44"
  RELEASE_TAG="$TAG"
fi
if ((!VERIFY_ONLY)); then
  [[ -n "$IDENTITY" ]] || die "--identity \"Developer ID Application: ...\" is needed"
  [[ -n "$PROFILE" ]] || die "--notary-profile <name> is needed"
fi

for tool in gh ditto shasum plutil; do command -v "$tool" >/dev/null || die "$tool is missing"; done
if ((!VERIFY_ONLY)); then
  for tool in codesign xcrun spctl; do command -v "$tool" >/dev/null || die "$tool is missing"; done
fi
gh api user --jq .login >/dev/null 2>&1 || die "gh is not signed in (gh auth login)"

if [[ -z "$REPO" ]]; then
  REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null)" \
    || die "cannot tell which repository: run this inside a clone or pass --repo owner/name"
fi
[[ "$REPO" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die "--repo should look like owner/name"
WORKFLOW_PATH="$REPO/.github/workflows/release.yml"

# ---- Work folder, outside iCloud -------------------------------------------
WORK="$(mktemp -d /private/var/tmp/lectern-sign.XXXXXX)" || die "no work folder"
case "$(cd "$WORK" && pwd -P)" in
  *"Mobile Documents"*|*"CloudStorage"*|"$HOME/Desktop"*|"$HOME/Documents"*) rm -rf "$WORK"; die "the work folder is in a synced place" ;;
esac
OK=0
cleanup() {
  if ((OK && !KEEP)); then rm -rf "$WORK"; else echo "sign-release: work folder kept: $WORK" >&2; fi
}
trap cleanup EXIT

# ---- 1 and 2. The run and the commit ------------------------------------------
say "Finding the release build"
if [[ -n "$TAG" ]]; then
  EXPECT_COMMIT="$(gh api "repos/$REPO/commits/$TAG" --jq .sha)" || die "cannot resolve tag $TAG"
  [[ "$EXPECT_COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "tag $TAG did not resolve to a commit"
  RUN_ID="$(gh run list -R "$REPO" --workflow release.yml --branch "$TAG" --event push \
    --status success --limit 1 --json databaseId --jq '.[0].databaseId // empty')"
  [[ -n "$RUN_ID" ]] || die "no successful release.yml run for tag $TAG yet"
  SOURCE_REF="refs/tags/$TAG"
else
  SOURCE_REF="refs/heads/main"
fi
echo "repository $REPO, run $RUN_ID, commit $EXPECT_COMMIT"

gh run view "$RUN_ID" -R "$REPO" --json workflowName,conclusion,status,headSha,event > "$WORK/run.json"
[[ "$(plutil -extract workflowName raw -o - "$WORK/run.json")" == "Release build" ]] || die "run $RUN_ID is not the Release build workflow"
[[ "$(plutil -extract conclusion raw -o - "$WORK/run.json")" == "success" ]] || die "run $RUN_ID did not succeed"
[[ "$(plutil -extract headSha raw -o - "$WORK/run.json")" == "$EXPECT_COMMIT" ]] || die "run $RUN_ID built a different commit from the one expected"

compare="$(gh api "repos/$REPO/compare/main...$EXPECT_COMMIT" --jq .status)" || die "cannot compare $EXPECT_COMMIT with main"
case "$compare" in identical|behind) ;; *) die "commit $EXPECT_COMMIT is not on main ($compare)" ;; esac

# ---- 3. Download and verify ------------------------------------------------------
say "Downloading the unsigned app"
mkdir -p "$WORK/dl"
gh run download "$RUN_ID" -R "$REPO" -n "lectern-unsigned-$EXPECT_COMMIT" -D "$WORK/dl"
shopt -s nullglob
zips=("$WORK/dl"/Lectern-*-unsigned-*.zip)
((${#zips[@]} == 1)) || die "expected one unsigned zip in the artifact, found ${#zips[@]}"
ZIP="${zips[0]}"
ZIPNAME="$(basename "$ZIP")"
[[ "$ZIPNAME" == *"-unsigned-${EXPECT_COMMIT:0:12}.zip" ]] || die "the zip is named for a different commit: $ZIPNAME"
[[ -f "$ZIP.sha256" ]] || die "the checksum file is missing"

say "Verifying the build provenance attestation"
gh attestation verify "$ZIP" -R "$REPO" \
  --signer-workflow "$WORKFLOW_PATH" \
  --source-digest "$EXPECT_COMMIT" \
  --source-ref "$SOURCE_REF" \
  --deny-self-hosted-runners >/dev/null \
  || die "attestation did not verify for $REPO, $WORKFLOW_PATH, $EXPECT_COMMIT, $SOURCE_REF"
echo "attestation verified: repository, workflow, commit and ref match"

say "Checking the checksum"
(cd "$WORK/dl" && shasum -a 256 -c "$ZIPNAME.sha256") || die "checksum mismatch"

# ---- 4. Unpack and compare the entitlements -----------------------------------------
say "Unpacking"
mkdir -p "$WORK/unsigned"
ditto -x -k "$ZIP" "$WORK/unsigned"
APP="$WORK/unsigned/Lectern.app"
[[ -d "$APP" ]] || die "no Lectern.app in the zip"
VERSION="$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
[[ "$ZIPNAME" == "Lectern-$VERSION-unsigned-"* ]] || die "app version $VERSION does not match the zip name $ZIPNAME"
echo "Lectern $VERSION"

say "Comparing the entitlements with the repository at that commit"
gh api -H "Accept: application/vnd.github.raw" \
  "repos/$REPO/contents/Lectern/Lectern.entitlements?ref=$EXPECT_COMMIT" > "$WORK/entitlements.repo.plist"
command -v codesign >/dev/null || die "codesign is missing"
codesign -d --entitlements - --xml "$APP" > "$WORK/entitlements.app.raw" 2>/dev/null || true
# Older and newer codesign write the plist with or without a prefix: keep from the first "<?xml".
awk '/<\?xml/ {p=1} p' "$WORK/entitlements.app.raw" > "$WORK/entitlements.app.plist"
plutil -convert xml1 -o "$WORK/e1.xml" "$WORK/entitlements.repo.plist"
plutil -convert xml1 -o "$WORK/e2.xml" "$WORK/entitlements.app.plist" || die "could not read the entitlements from the app"
# The Release configuration does not use Lectern.entitlements (only Debug does), so the unsigned
# app carries Xcode's own two ad hoc entitlements. Allow only those, then sign with the file from
# the commit, which replaces them. The signed app is compared with that file after signing (step 6).
keys_of() { plutil -p "$1" | grep -oE '"[^"]+" =>' | tr -d '" =>' | sort; }
unexpected="$(keys_of "$WORK/e2.xml" | grep -vxE 'com\.apple\.security\.files\.user-selected\.read-write|com\.apple\.security\.get-task-allow' || true)"
[[ -z "$unexpected" ]] || die "the unsigned app carries entitlements nobody expected: $(tr '\n' ' ' <<<"$unexpected")"
plutil -lint "$WORK/entitlements.repo.plist" >/dev/null || die "Lectern.entitlements at $EXPECT_COMMIT is not a valid plist"
repo_keys="$(keys_of "$WORK/e1.xml")"
grep -qx 'com.apple.security.get-task-allow' <<<"$repo_keys" && die "Lectern.entitlements carries get-task-allow, which Apple's notary rejects"
repo_dump="$(plutil -p "$WORK/e1.xml")"
for key in com.apple.security.device.camera com.apple.security.device.audio-input; do
  grep -qF "\"$key\" => true" <<<"$repo_dump" || die "Lectern.entitlements at $EXPECT_COMMIT does not grant $key, so the hardened runtime would block it"
done
echo "unsigned app carries only Xcode's ad hoc entitlements; will sign with Lectern.entitlements from $EXPECT_COMMIT"

if ((VERIFY_ONLY)); then
  say "Verified only: nothing signed, notarised or uploaded"
  OK=1
  exit 0
fi

# ---- 5. Sign inside out --------------------------------------------------------------------
say "Signing (deepest first, hardened runtime, timestamp)"
sign() { codesign --force --timestamp --options runtime --sign "$IDENTITY" "$@"; }

# Every Mach-O file and nested bundle except the main executable, deepest first.
nested=()
while IFS= read -r -d '' f; do
  [[ "$f" == "$APP/Contents/MacOS/Lectern" ]] && continue
  if [[ -d "$f" ]] || [[ "$(file -b "$f")" == *Mach-O* ]]; then nested+=("$f"); fi
done < <(find "$APP/Contents" \( -type f -o -type d \( -name '*.framework' -o -name '*.bundle' -o -name '*.xpc' -o -name '*.app' \) \) -print0)
if ((${#nested[@]})); then
  while IFS= read -r f; do
    sign "$f"
  done < <(for f in "${nested[@]}"; do printf '%s\t%s\n' "$(awk -F/ '{print NF}' <<<"$f")" "$f"; done | sort -rn | cut -f2-)
fi
sign --entitlements "$WORK/entitlements.repo.plist" "$APP"

# ---- 6. Verify, notarise, staple ------------------------------------------------------------
say "Checking the signature"
codesign --verify --deep --strict --verbose=2 "$APP"
details="$(codesign -dv --verbose=4 "$APP" 2>&1)"
grep -q 'flags=.*runtime' <<<"$details" || die "the hardened runtime flag is missing"
grep -q '^Timestamp=' <<<"$details" || die "no secure timestamp"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | awk '/<\?xml/ {p=1} p' > "$WORK/entitlements.signed.plist"
plutil -convert xml1 -o "$WORK/e3.xml" "$WORK/entitlements.signed.plist" || die "could not read the entitlements from the signed app"
cmp -s "$WORK/e1.xml" "$WORK/e3.xml" || die "the signed app's entitlements differ from Lectern/Lectern.entitlements at $EXPECT_COMMIT"
echo "signed entitlements match the repository file"
if [[ -n "$TEAM_ID" ]]; then
  grep -q "^TeamIdentifier=$TEAM_ID\$" <<<"$details" || die "the team identifier is not the one given"
fi

say "Notarising (waits for Apple)"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/notarise.zip"
xcrun notarytool submit "$WORK/notarise.zip" --keychain-profile "$PROFILE" --wait --output-format json > "$WORK/notary.json"
status="$(plutil -extract status raw -o - "$WORK/notary.json" 2>/dev/null || true)"
sub_id="$(plutil -extract id raw -o - "$WORK/notary.json" 2>/dev/null || true)"
if [[ "$status" != "Accepted" ]]; then
  [[ -n "$sub_id" ]] && xcrun notarytool log "$sub_id" --keychain-profile "$PROFILE" "$WORK/notary-log.json" || true
  die "notarisation ended as \"${status:-unknown}\" (submission ${sub_id:-unknown}); the log, if any, is $WORK/notary-log.json"
fi
echo "notarisation accepted (submission $sub_id)"

say "Stapling and checking"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
spctl -a -t exec -vv "$APP"

# ---- 7. Package ----------------------------------------------------------------------------------
say "Packaging"
mkdir -p "$WORK/out"
FINAL="Lectern-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$WORK/out/$FINAL"
(cd "$WORK/out" && shasum -a 256 "$FINAL" > "$FINAL.sha256" && cat "$FINAL.sha256")

# ---- 8. Draft release -----------------------------------------------------------------------------
say "Creating a DRAFT release"
UNSIGNED_SUM="$(cut -d' ' -f1 "$ZIP.sha256")"
cat > "$WORK/notes.md" <<EOF
Lectern $VERSION, built from commit $EXPECT_COMMIT.

Signed with Developer ID and notarised by Apple. Needs an Apple silicon Mac running macOS 14.1 or later. Eye contact also needs an M2 or newer chip and Locked Gaze installed at /Applications/Locked Gaze.app.

The unsigned app this was made from was built by GitHub Actions run $RUN_ID and carries a build provenance attestation (SHA-256 $UNSIGNED_SUM). Check it with:

    gh attestation verify Lectern-$VERSION-unsigned-${EXPECT_COMMIT:0:12}.zip -R $REPO

The SHA-256 of the download is in Lectern-$VERSION.zip.sha256.
EOF
args=(--repo "$REPO" --draft --title "Lectern $VERSION" --notes-file "$WORK/notes.md" --target "$EXPECT_COMMIT")
[[ -n "$TAG" ]] && args+=(--verify-tag)
gh release create "$RELEASE_TAG" "$WORK/out/$FINAL" "$WORK/out/$FINAL.sha256" "${args[@]}"
echo "draft release created for $RELEASE_TAG. Look it over on GitHub, then publish it yourself."
OK=1
