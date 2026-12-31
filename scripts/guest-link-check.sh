#!/bin/bash
# The direct connection of "one link" (step 20 L) checked in one process over 127.0.0.1: tones and made-up pictures,
# under a sandbox that denies the camera,
# the microphone and any traffic that is not to this Mac. Nothing on screen. A developer tool, not part of the app.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
FW=$(ls -d "$ROOT"/.build/DerivedData*/SourcePackages/artifacts/webrtc/WebRTC/WebRTC.xcframework/macos-x86_64_arm64 2>/dev/null | head -1)
[ -n "$FW" ] || { echo "Build the app once first: the WebRTC package is not here."; exit 2; }
OUT="$ROOT/.build/tmp/guest-link-check"
swiftc -suppress-warnings -import-objc-header App/GuestLink/Greenroom-Bridging-Header.h -F "$FW" -framework WebRTC \
  -Xlinker -rpath -Xlinker "$FW" App/GuestLink/GuestLinkRules.swift App/GuestLink/GuestAudioDevice.swift \
  App/GuestLink/DirectPeer.swift App/GuestLink/PhoneTiming.swift scripts/guest-link/peer/main.swift -o "$OUT"
exec sandbox-exec -p '(version 1)(allow default)(deny device-microphone)(deny device-camera)(deny network-outbound (remote ip "*:*"))(allow network-outbound (remote ip "localhost:*"))' "$OUT"
