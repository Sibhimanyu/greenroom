#!/bin/bash
# The whole direct path of "one link" on this Mac alone: the room page in headless Chrome with a fake camera and
# microphone, the introduction desk on 127.0.0.1, and the app's DirectLine and DirectPeer. Loopback only, no window,
# no real camera or microphone, a throwaway Chrome profile with a mock keychain. A developer tool.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# With "limits": the connection limit, a busy room, a lost guest and somebody turned away, in place of the usual path.
if [ "${1:-}" = "limits" ]; then MAC_MAIN=scripts/guest-link/limits/main.swift; DRIVER=scripts/guest-link/drive-limits.js
else MAC_MAIN=scripts/guest-link/line/main.swift; DRIVER=scripts/guest-link/drive-page.js; fi
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[ -x "$CHROME" ] || { echo "Google Chrome isn't here."; exit 2; }
FW=$(ls -d "$ROOT"/.build/DerivedData*/SourcePackages/artifacts/webrtc/WebRTC/WebRTC.xcframework/macos-x86_64_arm64 2>/dev/null | head -1)
[ -n "$FW" ] || { echo "Build the app once first: the WebRTC package is not here."; exit 2; }
mkdir -p .build/tmp
# Everything this run writes, and every port it opens, is its own: two checks at once used to share both and fail.
RUN="$(mktemp -d "$ROOT/.build/tmp/page-XXXXXX")"
OUT="$RUN/mac"
# The app's own version, so the program says it as the app does and the server's check is the real one.
VERSION=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml | head -1)
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>%s</string></dict></plist>' "$VERSION" > "$RUN/Info.plist"
swiftc -suppress-warnings -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$RUN/Info.plist" -import-objc-header App/GuestLink/Greenroom-Bridging-Header.h -F "$FW" -framework WebRTC \
  -Xlinker -rpath -Xlinker "$FW" App/GuestLink/GuestLinkRules.swift App/GuestLink/GuestAudioDevice.swift \
  App/GuestLink/DirectPeer.swift App/GuestLink/DirectLine.swift App/GuestLink/GuestSound.swift App/Presentation/PresenterSoundRules.swift App/Presentation/PresenterSoundCore.swift \
  App/Account/ServiceClient.swift \
  "$MAC_MAIN" -o "$OUT" || exit 1
PROFILE="$RUN/chrome"; MARKS="$RUN/marks"; mkdir -p "$PROFILE" "$MARKS"
node scripts/guest-link/local-server.js 0 > "$RUN/server.log" 2>&1 & SERVER=$!
for _ in $(seq 1 50); do grep -q '^PORT ' "$RUN/server.log" && break; sleep 0.2; done
PORT=$(sed -n 's/^PORT //p' "$RUN/server.log" | head -1)
[ -n "$PORT" ] || { echo "The local server did not start."; cat "$RUN/server.log"; exit 1; }
"$OUT" "http://127.0.0.1:$PORT" "$MARKS" > "$OUT.log" 2>&1 & MAC=$!
for _ in $(seq 1 50); do grep -q '^LINK ' "$OUT.log" && break; sleep 0.2; done
ADDRESS=$(sed -n 's/^LINK //p' "$OUT.log" | head -1)
"$CHROME" --headless=new --remote-debugging-port=0 --user-data-dir="$PROFILE" --no-first-run --no-default-browser-check \
  --use-mock-keychain --password-store=basic --disable-background-networking --host-resolver-rules="MAP * ~NOTFOUND, EXCLUDE 127.0.0.1" --use-fake-device-for-media-stream --use-fake-ui-for-media-stream \
  --allow-loopback-in-peer-connection --disable-features=WebRtcHideLocalIpsWithMdns --mute-audio about:blank >/dev/null 2>&1 & BROWSER=$!
# Chrome writes the port it took here.
for _ in $(seq 1 100); do [ -s "$PROFILE/DevToolsActivePort" ] && break; sleep 0.1; done
DEBUG_PORT=$(head -1 "$PROFILE/DevToolsActivePort" 2>/dev/null)
node "$DRIVER" "${DEBUG_PORT:-0}" "$ADDRESS" "$MARKS"; PAGE_RC=$?
wait $MAC; RC=$?
[ "$PAGE_RC" -eq 0 ] || RC=1
kill $BROWSER $SERVER 2>/dev/null; sleep 1
grep -v '^LINK ' "$OUT.log" | grep -E '^(ok|FAIL|PAGE)'
rm -rf "$RUN"
exit $RC
