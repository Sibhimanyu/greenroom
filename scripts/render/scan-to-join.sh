#!/bin/bash
# The scan-to-join sheet (ScanToJoinSheet) off screen, sample data only: "Add a phone camera" (waiting, connected, a problem)
# and "Invite a co-host", light and dark. No app launch, no window on screen, no focus.
# Usage: scripts/render/scan-to-join.sh [outdir]   (default $TMPDIR/greenroom-render/scan-to-join)
NAME=scan-to-join; source "$(dirname "$0")/lib.sh"
write_brand
render scan-to-join-render scan-to-join-main.swift App/UI/ScanToJoinSheet.swift App/UI/ScanToJoinRules.swift App/WifiCam/QRCodeImage.swift "$STAGE/Brand.swift"
finish
