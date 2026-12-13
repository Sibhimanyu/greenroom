#!/bin/bash
# The setup guide's Zoom step ("Connect Zoom"), off screen, sample data (no real names or keys):
# the import shortcut, the three numbered parts (Meeting app, Hosting app, Check) with only the
# current one open, Sign in with Zoom as a quiet Coming soon row, and the footer's note, for:
# nothing filled in, part 1 done, parts 1 and 2 done, all done and checked, and a check with
# failures (missing scopes, so the Hosting app opens with the missing marks); Set up for me: fresh
# (the button and Guide me instead), preparing, running (with Stop), handed over (its note), and the
# sheet's form (ZoomSetUpForMeForm) with and without existing apps; the part in progress with its
# step line from the Zoom window; light and dark.
# ZoomGuideStep is what renders; the coordinator-fed check rows are cut out of ZoomCheckPanel.swift.
# Usage: scripts/render/zoom-guide.sh [outdir]   (default $TMPDIR/greenroom-render/zoom-guide)
NAME=zoom-guide; source "$(dirname "$0")/lib.sh"
write_brand
awk '/^extension ZoomSignInSection \{/{skip=1} skip&&/^}/{skip=0; next} !skip' App/UI/ZoomSignInSection.swift > "$STAGE/ZoomSignInSection.swift"
awk '/^struct (ZoomSignInCheckRow|ZoomSetupCheckRow): View \{/{skip=1} skip&&/^}/{skip=0; next} !skip' App/UI/ZoomCheckPanel.swift > "$STAGE/ZoomCheckPanel.swift"
printf 'import SwiftUI\nstruct ZoomSignInCheckRow: View { var body: some View { EmptyView() } }\n' > "$STAGE/CheckRowStub.swift"
render zoom-guide-render zoom-guide-main.swift App/UI/ZoomGuideStep.swift App/UI/ZoomScopeChecklist.swift \
  "$STAGE/ZoomSignInSection.swift" "$STAGE/ZoomCheckPanel.swift" "$STAGE/CheckRowStub.swift" "$STAGE/Brand.swift" \
  App/UI/SettingsKit.swift App/UI/Fields.swift App/UI/Glass.swift App/UI/Tiles.swift App/UI/TileAppearance.swift \
  App/Zoom/ZoomScopes.swift App/Zoom/ZoomMarketplaceGuide.swift App/Zoom/ZoomUserAuthRules.swift \
  App/Zoom/ZoomRouteRules.swift App/Zoom/ZoomRouteChoiceRules.swift App/Zoom/ZoomSignInAvailability.swift \
  App/Zoom/ZoomGuideFlowRules.swift App/Zoom/ZoomSetupFlow.swift App/Zoom/ZoomPageSnapshot.swift App/Zoom/ZoomPage.swift App/Zoom/SetupForMe.swift App/Zoom/ZoomActor.swift App/Zoom/ZoomActorRules.swift App/UI/ZoomSetUpForMeForm.swift App/Zoom/ZoomMarketplacePages.swift App/Zoom/ZoomStartOverRules.swift App/UI/ZoomStartOverButton.swift App/Zoom/ZoomSetupCheckRules.swift App/Zoom/ZoomCheckActionRules.swift \
  App/Zoom/ZoomPersonalRoom.swift App/Zoom/ZoomServerToServerClient.swift App/Zoom/NewMeetingRequest.swift App/Zoom/MeetingEditRules.swift App/Zoom/PersonalRoomSettingsRules.swift
finish
