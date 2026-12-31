#!/bin/bash
# The session page's Feedback tab off screen, sample data only (docs/specs/feedback.md FB2): written feedback
# (a summary), not yet written (Get feedback), and a take with no crew feedback yet.
# Usage: scripts/render/session-feedback.sh [outdir]   (default $TMPDIR/greenroom-render/session-feedback)
NAME=session-feedback; source "$(dirname "$0")/lib.sh"
write_brand
printf 'import SwiftUI\nenum Collapse { static var animation: Animation? { nil } }\n' > "$STAGE/CollapseStub.swift"
{ echo "import Foundation"; awk '/^\/\/ MARK: Events/{p=1} /^\/\/ MARK: The timeline/{p=0} p' App/Recording/LayerTimeline.swift; sed -n '/^struct LayerRect/,/^}/p' App/Recording/LayerTimeline.swift; } > "$STAGE/LayerEvents.swift"
render session-feedback-render session-feedback-main.swift "$STAGE/Brand.swift" "$STAGE/CollapseStub.swift" \
  App/UI/SessionFeedbackPanel.swift App/UI/SessionFeedbackRules.swift \
  App/UI/SessionTimelinePanel.swift App/UI/SessionMoments.swift App/UI/SessionDetailRules.swift \
  App/UI/Segmented.swift App/UI/SegmentedMath.swift \
  App/Recording/SessionTimelineRules.swift App/Recording/ChatLogRules.swift App/Recording/QuestionTrack.swift App/Recording/QuestionLog.swift App/Recording/TakeFiles.swift "$STAGE/LayerEvents.swift"
finish
