#!/bin/bash
# The purpose step of a Zoom window opened from a check line (docs/specs/zoom-setup-assist.md, R20), off screen: the
# bar (ZoomBarView) and the coach card (the real ZoomCoachScript on the Created apps mock) for missing scopes (on the
# page, away from it, one left, done), keys (also failing) and activation; light and dark. Asserts the card's text
# equals the CoachDrawing. Usage: scripts/render/zoom-purpose.sh [outdir]   (default $TMPDIR/greenroom-render/zoom-purpose)
NAME=zoom-purpose; source "$(dirname "$0")/lib.sh"
write_brand
export COACH_MARK="$ROOT/Branding/greenroom-mark/png/App-icon-64.png"
export ACTOR_MOCKS="$ROOT/scripts/render/actor-mocks"
render zoom-purpose-render zoom-purpose-main.swift "$STAGE/Brand.swift" App/UI/ZoomBarView.swift App/Zoom/ZoomPurposeRules.swift \
  App/Zoom/ZoomSetupFlow.swift App/Zoom/ZoomPageSnapshot.swift App/Zoom/ZoomMarketplacePages.swift App/Zoom/ZoomScopes.swift \
  App/Zoom/ZoomPage.swift App/Zoom/ZoomSetupCheckRules.swift App/Zoom/ZoomCheckActionRules.swift App/Zoom/ZoomMarketplaceGuide.swift \
  App/Zoom/ZoomStartOverRules.swift App/Zoom/ZoomGuideFlowRules.swift App/Zoom/ZoomUserAuthRules.swift App/Zoom/ZoomRouteRules.swift \
  App/Zoom/ZoomRouteChoiceRules.swift App/Zoom/ZoomSignInAvailability.swift App/Zoom/ZoomPersonalRoom.swift \
  App/Zoom/ZoomServerToServerClient.swift App/Zoom/NewMeetingRequest.swift App/Zoom/MeetingEditRules.swift App/Zoom/PersonalRoomSettingsRules.swift App/Zoom/ZoomRecordingSettingsRules.swift \
  App/Zoom/ZoomPageScript.swift App/Zoom/ZoomActorRules.swift App/Zoom/ZoomCoachScript.swift
finish
