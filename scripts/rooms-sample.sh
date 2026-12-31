#!/bin/bash
# Builds "Rooms Sample" (.build/Rooms Sample.app): the Kit, the Store and the five screen folders on sample
# data, compiled as the renders are, with no engine. Never installed anywhere.
# Usage: scripts/rooms-sample.sh                   opens it, to click through
#        scripts/rooms-sample.sh --shots <folder>  draws every state in a real window, takes no focus, quits
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHOTS=""
case "${1:-}" in
  "") ;;
  --shots) [ -n "${2:-}" ] || { echo "--shots needs a folder" >&2; exit 2; }
           mkdir -p "$2"; SHOTS="$(cd "$2" && pwd)" ;;
  *) echo "usage: scripts/rooms-sample.sh [--shots <folder>]" >&2; exit 2 ;;
esac
cd "$ROOT"
export TMPDIR="$ROOT/.build/tmp/rooms/sample/"
mkdir -p "$TMPDIR"
APP="$ROOT/.build/Rooms Sample.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp App/UI/Rooms/Resources/* "$APP/Contents/Resources/"

# Compiled as the renders compile (scripts/render/lib.sh), which adds any file the list does not name yet.
NAME="rooms-sample"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
RENDER_NO_RUN=1
set -- "${TMPDIR}out"
source "$ROOT/scripts/render/lib.sh"
source scripts/rooms-sources.txt
write_brand
render "$NAME" ../../rooms-sample/main.swift "$STAGE/Brand.swift" $ROOMS_SCREENS
cp "$STAGE/$NAME" "$APP/Contents/MacOS/Rooms Sample"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.sibhimanyu.greenroom.rooms.sample</string>
  <key>CFBundleName</key><string>Rooms Sample</string>
  <key>CFBundleExecutable</key><string>Rooms Sample</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"

if [ -n "$SHOTS" ]; then
  "$APP/Contents/MacOS/Rooms Sample" --shots "$SHOTS"
else
  open "$APP"
fi
