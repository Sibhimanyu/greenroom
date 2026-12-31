#!/bin/bash
# Reads a BUILT app and fails if it is not who its configuration says it is (App/AppIdentity.swift): a Debug
# build is Greenroom Rooms, which must not be taken for Greenroom; a Release build is Greenroom. Run after
# scripts/check.sh. Opens nothing.
# Usage: scripts/rooms-identity.sh [path/to/App.app]   (its name says which: "Greenroom Rooms.app" or "Greenroom.app")
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1:-${DERIVED_DATA:-$ROOT/.build/DerivedData}/Build/Products/Debug/Greenroom Rooms.app}"
PLIST="$APP/Contents/Info.plist"
[ -f "$PLIST" ] || { echo "IDENTITY FAILED: no built app at $APP (run scripts/check.sh first)"; exit 1; }

bad=0
no() { echo "  $1"; bad=1; }
get() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null; }
want() { [ "$(get "$1")" = "$2" ] || no "$1 is '$(get "$1")', not '$2'"; }

case "$(basename "$APP")" in
  "Greenroom Rooms.app") kind=Debug name="Greenroom Rooms" id=com.sibhimanyu.greenroom.rooms scheme=greenroom-rooms ;;
  "Greenroom.app") kind=Release name=Greenroom id=com.sibhimanyu.greenroom scheme=greenroom ;;
  *) echo "IDENTITY FAILED: $APP is neither Greenroom Rooms.app nor Greenroom.app"; exit 1 ;;
esac

want CFBundleIdentifier "$id"
want CFBundleName "$name"
want CFBundleExecutable "$name"
want CFBundleURLTypes:0:CFBundleURLName "$id"
want CFBundleURLTypes:0:CFBundleURLSchemes:0 "$scheme"
[ -z "$(get CFBundleURLTypes:0:CFBundleURLSchemes:1)" ] || no "a second link address is registered"
[ -z "$(get CFBundleURLTypes:1)" ] || no "a second URL type is registered"
if [ "$kind" = Debug ]; then
  get SUFeedURL >/dev/null && no "SUFeedURL is set: a development build must have no update feed"
  want SUEnableAutomaticChecks false
else
  want SUFeedURL https://sibhimanyu.github.io/greenroom/appcast.xml
  want SUEnableAutomaticChecks true
  [ -n "$(get SUPublicEDKey)" ] || no "SUPublicEDKey is missing"
fi

# The code, including the Debug build's separate dylib.
words="$(find "$APP/Contents/MacOS/" -type f -o -type l | while IFS= read -r f; do strings -a "$f"; done)"
has() { printf '%s\n' "$words" | grep -E -- "$1" >/dev/null; }
# Both sets of values are in both builds (AppIdentity keeps them as plain data for the tests), so the everyday
# names being inside proves nothing: what a build USES is `AppIdentity.current`, held by AppIdentityTests.
if [ "$kind" = Debug ]; then
  has 'com\.sibhimanyu\.greenroom\.rooms\.secrets' || no "this app's Keychain name is not in the build"
else
  has 'com\.sibhimanyu\.greenroom\.secrets' || no "Greenroom's Keychain name is not in the build"
  has '[Gg]reenroomDebugBuild' && no "the Debug build's stamp is inside"
  get GreenroomDebugBuild >/dev/null && no "the Debug build's stamp is in Info.plist"
fi

[ "$bad" = 0 ] || { echo "IDENTITY FAILED ($kind): $APP"; exit 1; }
echo "IDENTITY OK ($kind)"
