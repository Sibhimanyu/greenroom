#!/bin/bash
# The setup for somebody new, every page and state, on sample people and a drawn stand-in for the camera. No app
# launch, no window shown, no camera, no permission question.
# Out: .context/d29-setup/<state>[-dark][-small].png
set -euo pipefail
ROOMS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$ROOMS_DIR/../.." && pwd)"
export TMPDIR="$ROOT/.build/tmp/rooms/setup.$$/"
mkdir -p "$TMPDIR"
have="$ROOT/.context/d29-setup"
NAME="rooms-setup"
RENDER_OPT="-Onone -target $(uname -m)-apple-macos14.0"
set -- "${TMPDIR}out"
source "$ROOMS_DIR/lib.sh"
source "$ROOT/scripts/rooms-sources.txt"
write_brand
# The screens name the camera's picture type and, in one log line, the engine: the first is compiled, the second stood in.
printf '@MainActor enum CoordinatorController { static func sessionLog(_ line: String) {} }\n' > "$STAGE/EngineStub.swift"
render rooms-setup rooms-setup-main.swift "$STAGE/Brand.swift" "$STAGE/EngineStub.swift" "$RENDER_DIR/swift/rooms-harness.swift" $ROOMS_SCREENS \
  App/Stage/CameraPicture.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift
finish
mkdir -p "$have"
mv -f "$OUT"/*.png "$have/"
echo "rooms-setup: in $have"
rm -rf "$TMPDIR"
