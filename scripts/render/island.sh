#!/bin/bash
# The island's states off screen, on a notch display and on one without (centring check):
# starting (Connecting to Zoom, ring, Cancel), live, recording, countdown, toasts, a failure,
# a prompt. The real NotchPillView is compiled from App/UI/NotchStatusController.swift with its
# `private` lifted; sample text only, nothing is launched.
# Usage: scripts/render/island.sh [outdir] (default $TMPDIR/greenroom-render/island)
NAME=island; source "$(dirname "$0")/lib.sh"
write_brand
sed 's/^private struct NotchPillView/struct NotchPillView/' App/UI/NotchStatusController.swift > "$STAGE/NotchStatusController.swift"
render island-render island-main.swift "$STAGE/Brand.swift" "$STAGE/NotchStatusController.swift" \
  App/UI/NotchStatusRules.swift App/Zoom/ParticipantRecordingRules.swift App/UI/Glass.swift App/UI/MeetingTheme.swift App/Zoom/HandNoticeRules.swift
finish
