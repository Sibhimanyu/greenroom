#!/bin/bash
# Join a meeting (spec docs/specs/studio-recording.md R17), off screen, sample data only: Home's action
# row (Start with the quiet "Join a meeting" beside it, and Join disabled while a session runs) and the
# panel in its states (empty, not a link, a number that needs a passcode, a link that carries one);
# light and dark. The coordinator-bound wrapper is cut out; HomeJoinAction and JoinMeetingContent render.
# Usage: scripts/render/join.sh [outdir]   (default $TMPDIR/greenroom-render/join)
NAME=join; source "$(dirname "$0")/lib.sh"
write_brand
awk '/^\/\/\/ The panel in its window/{exit} {print}' App/UI/JoinMeetingSheet.swift > "$STAGE/JoinMeetingSheet.swift"
render join-render join-main.swift "$STAGE/JoinMeetingSheet.swift" "$STAGE/Brand.swift" \
  App/JoinRules.swift App/Zoom/ZoomMeetingLinkParser.swift App/LiveExitRules.swift \
  App/UI/MeetingSheetKit.swift App/UI/Fields.swift App/UI/Segmented.swift App/UI/SegmentedMath.swift
finish
