#!/bin/bash
# Writes where this build came from into the built Info.plist, so Island can
# find its git clone and update itself from it (see ./island and
# boringNotch/island/update/). Runs as the "Inject Island Build Info" phase,
# before code signing.
set -euo pipefail

PLIST="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
[ -f "$PLIST" ] || { echo "inject-build-info: $PLIST missing" >&2; exit 0; }

GIT=/usr/bin/git
ROOT=$(cd "${SRCROOT}" && pwd -P)
BRANCH=$("$GIT" -C "$ROOT" symbolic-ref --quiet --short HEAD 2>/dev/null || echo "")
COMMIT=$("$GIT" -C "$ROOT" rev-parse HEAD 2>/dev/null || echo "")
DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)

set_key() {
  /usr/libexec/PlistBuddy -c "Delete :$1" "$PLIST" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$PLIST"
}
set_key IslandSourceRoot "$ROOT"
set_key IslandBranch "$BRANCH"
set_key IslandCommit "$COMMIT"
set_key IslandBuildDate "$DATE"
echo "inject-build-info: $ROOT ${BRANCH:-detached}@${COMMIT:0:9}"
# Declared as the phase's output so Xcode orders this after ProcessInfoPlistFile.
mkdir -p "${DERIVED_FILE_DIR}" && touch "${DERIVED_FILE_DIR}/island-build-info.stamp"
