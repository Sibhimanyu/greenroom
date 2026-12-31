#!/bin/bash
# A private line between the host and one direct guest reaches nobody else: the app's DirectLine against the
# introduction desk on 127.0.0.1, with stand-ins for the guests' connections. No browser, window, camera or
# microphone. A developer tool.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
mkdir -p .build/tmp
RUN="$(mktemp -d "$ROOT/.build/tmp/private-XXXXXX")"
VERSION=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml | head -1)
printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>%s</string></dict></plist>' "$VERSION" > "$RUN/Info.plist"
swiftc -suppress-warnings -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$RUN/Info.plist" \
  App/GuestLink/GuestLinkRules.swift App/GuestLink/DirectLine.swift App/GuestLink/GuestSound.swift App/Presentation/PresenterSoundRules.swift App/Presentation/PresenterSoundCore.swift \
  App/Account/ServiceClient.swift scripts/guest-link/private/main.swift -o "$RUN/mac" || { rm -rf "$RUN"; exit 1; }
node scripts/guest-link/local-server.js 0 > "$RUN/server.log" 2>&1 & SERVER=$!
for _ in $(seq 1 50); do grep -q '^PORT ' "$RUN/server.log" && break; sleep 0.2; done
PORT=$(sed -n 's/^PORT //p' "$RUN/server.log" | head -1)
RC=1
[ -n "$PORT" ] && { "$RUN/mac" "http://127.0.0.1:$PORT"; RC=$?; } || { echo "The local server did not start."; cat "$RUN/server.log"; }
kill $SERVER 2>/dev/null
rm -rf "$RUN"
exit $RC
