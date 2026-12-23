#!/bin/bash
# The island's "<Name> asks to record the meeting" notice off screen (Allow / Deny, then
# "and 2 more", then a long name). The real NotchPillView is compiled from
# App/UI/NotchStatusController.swift with its `private` lifted; nothing is launched.
# Usage: scripts/render/record-request.sh [outdir] (default $TMPDIR/greenroom-render/record-request)
NAME=record-request; source "$(dirname "$0")/lib.sh"
write_brand
sed 's/^private struct NotchPillView/struct NotchPillView/' App/UI/NotchStatusController.swift > "$STAGE/NotchStatusController.swift"
render record-request-render record-request-main.swift "$STAGE/Brand.swift" "$STAGE/NotchStatusController.swift" \
  App/UI/NotchStatusRules.swift App/Zoom/ParticipantRecordingRules.swift App/UI/Glass.swift App/UI/MeetingTheme.swift
finish
