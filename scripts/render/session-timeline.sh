#!/bin/bash
# The session page's Timeline tab off screen, sample data only (docs/specs/studio-recording.md R63):
# All, the Chat filter with one message removed from the video, and an empty take.
# Usage: scripts/render/session-timeline.sh [outdir]   (default $TMPDIR/greenroom-render/session-timeline)
# Writes session-timeline-*.png; to keep them with the repo's other renders pass .context as the folder.
NAME=session-timeline; source "$(dirname "$0")/lib.sh"
write_brand
printf 'import SwiftUI\nenum Collapse { static var animation: Animation? { nil } }\n' > "$STAGE/CollapseStub.swift"
# Only LayerValue and LayerEvent from the layer timeline (the rest needs the stage), cut out as they are.
{ echo "import Foundation"; awk '/^\/\/ MARK: Events/{p=1} /^\/\/ MARK: The timeline/{p=0} p' App/Recording/LayerTimeline.swift; sed -n '/^struct LayerRect/,/^}/p' App/Recording/LayerTimeline.swift; } > "$STAGE/LayerEvents.swift"
render session-timeline-render session-timeline-main.swift "$STAGE/Brand.swift" "$STAGE/CollapseStub.swift" \
  App/UI/SessionTimelinePanel.swift App/UI/SessionMoments.swift App/UI/SessionDetailRules.swift \
  App/UI/Segmented.swift App/UI/SegmentedMath.swift \
  App/Recording/SessionTimelineRules.swift App/Recording/ChatLogRules.swift App/Recording/QuestionTrack.swift App/Recording/QuestionLog.swift App/Recording/TakeFiles.swift "$STAGE/LayerEvents.swift"
finish
