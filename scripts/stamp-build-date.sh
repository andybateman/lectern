#!/usr/bin/env bash
# Stamp the build date and time, as Pacific/Auckland time, into a built
# Info.plist: LecternBuildDate for the About box, and the copyright line so Get
# Info shows it too. Xcode runs this on every build. A plist path may be given.
set -euo pipefail

PLIST="${1:-${TARGET_BUILD_DIR:?}/${INFOPLIST_PATH:?}}"
export TZ=Pacific/Auckland LC_ALL=C

NOW=$(/bin/date +%s)
STAMP=$(/bin/date -r "$NOW" +%Y-%m-%dT%H:%M:%S%z | /usr/bin/sed -E 's/([0-9]{2})([0-9]{2})$/\1:\2/')
SHOWN=$(/bin/date -r "$NOW" '+%e %b %Y %H:%M')
COPYRIGHT=$(/usr/bin/plutil -extract NSHumanReadableCopyright raw "$PLIST")

/usr/bin/plutil -replace LecternBuildDate -string "$STAMP" "$PLIST"
# An incremental build may find the last build's date still there.
/usr/bin/plutil -replace NSHumanReadableCopyright -string "${COPYRIGHT%%. Built *}. Built ${SHOWN# }" "$PLIST"
