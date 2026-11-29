#!/bin/bash
# The "Zoom recording" group (Settings, Devices, Recording; spec docs/specs/zoom-recording-settings.md),
# off screen inside a grouped Form under "Include the meeting's audio", in every state: loading, ready
# (both toggle values), saving, kept, permission missing (own apps and signed in), not connected,
# failed and the read back failing; light and dark. Sample values only; nothing calls Zoom. The
# coordinator-bound wrapper is cut out; ZoomRecordingGroupView is what renders.
# Usage: scripts/render/zoom-recording.sh [outdir]   (default $TMPDIR/greenroom-render/zoom-recording)
NAME=zoom-recording; source "$(dirname "$0")/lib.sh"
write_brand
awk '/^\/\/\/ The group wired to the coordinator\./{exit} {print}' App/UI/ZoomRecordingGroupView.swift > "$STAGE/ZoomRecordingGroupView.swift"
render zoom-recording-render zoom-recording-main.swift "$STAGE/ZoomRecordingGroupView.swift" "$STAGE/Brand.swift" \
  App/Zoom/ZoomRecordingSettingsRules.swift
finish
