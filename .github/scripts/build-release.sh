#!/bin/bash
# Builds a universal, ad-hoc signed Release Island and packages it as
# Island-<version>.dmg, Island-<version>.zip and SHA256SUMS.txt in <out-dir>.
# Used by .github/workflows/ci.yml and release.yml; runs locally too.
#
#   .github/scripts/build-release.sh <version> <build-number> <out-dir>
set -euo pipefail

VERSION=${1:?version required}
BUILD_NUMBER=${2:?build number required}
OUT=${3:?output dir required}

root=$(cd "$(dirname "$0")/../.." && pwd -P)
DERIVED=${DERIVED_DATA:-$root/build/DerivedData-ci}
PACKAGES=${SOURCE_PACKAGES:-$root/build/SourcePackages}
PLISTBUDDY=/usr/libexec/PlistBuddy

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd -P)

# Hardened runtime stays off: ad-hoc signing has no Team ID, and library
# validation would then refuse MediaRemoteAdapter.framework at launch.
/usr/bin/xcodebuild build \
  -project "$root/boringNotch.xcodeproj" -scheme boringNotch \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$DERIVED" \
  -clonedSourcePackagesDirPath "$PACKAGES" \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
  PROVISIONING_PROFILE_SPECIFIER= ENABLE_HARDENED_RUNTIME=NO

BUILT="$DERIVED/Build/Products/Release/Island.app"
[ -d "$BUILT" ] || { echo "build-release: $BUILT missing" >&2; exit 1; }

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Island.app"
ditto "$BUILT" "$APP"

# IslandSourceRoot is the build machine's checkout path. Without it a
# downloaded copy doesn't try to update itself from a clone it doesn't have.
"$PLISTBUDDY" -c 'Delete :IslandSourceRoot' "$APP/Contents/Info.plist" 2>/dev/null || true
# Editing Info.plist breaks the outer signature only; nested code keeps its own.
/usr/bin/codesign --force --sign - "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"

for arch in arm64 x86_64; do
  /usr/bin/lipo "$APP/Contents/MacOS/Island" -verify_arch "$arch"
  /usr/bin/lipo "$APP/Contents/Helpers/codeisland-bridge" -verify_arch "$arch"
done
echo "build-release: Island $VERSION ($BUILD_NUMBER)" \
  "$("$PLISTBUDDY" -c 'Print :IslandBranch' "$APP/Contents/Info.plist" 2>/dev/null)@$("$PLISTBUDDY" -c 'Print :IslandCommit' "$APP/Contents/Info.plist" 2>/dev/null | cut -c1-9)"

ZIP="Island-$VERSION.zip"
DMG="Island-$VERSION.dmg"
rm -f "$OUT/$ZIP" "$OUT/$DMG" "$OUT/SHA256SUMS.txt"

/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$ZIP"

DMG_ROOT="$STAGE/dmg"
mkdir "$DMG_ROOT"
ditto "$APP" "$DMG_ROOT/Island.app"
ln -s /Applications "$DMG_ROOT/Applications"
# hdiutil sometimes fails with "Resource busy" on CI runners; retry it.
for try in 1 2 3; do
  /usr/bin/hdiutil create -volname Island -srcfolder "$DMG_ROOT" -ov -format UDZO "$OUT/$DMG" >/dev/null && break
  [ "$try" = 3 ] && exit 1
  sleep 5
done

(cd "$OUT" && /usr/bin/shasum -a 256 "$ZIP" "$DMG" > SHA256SUMS.txt && cat SHA256SUMS.txt)
