#!/bin/bash
# The waiting room list off screen, fake names: Admit all ready, one row Admitting, Admit all
# Admitting, and the plain failure line; each in a light and a dark system appearance (the
# meeting window itself is always dark). Usage: scripts/render/waiting-admit.sh [outdir]
# (default $TMPDIR/greenroom-render/waiting-admit)
NAME=waiting-admit; source "$(dirname "$0")/lib.sh"
write_brand
printf 'import SwiftUI\nstruct MenuPopUpOverlay: View { let label: String; var below = false; let entries: () -> [MenuEntry]; var body: some View { Color.clear } }\n' > "$STAGE/PopStub.swift"
printf 'struct KeyCombo: Equatable {}\n' > "$STAGE/KeyStub.swift"
render waiting-admit-render waiting-admit-main.swift "$STAGE/Brand.swift" "$STAGE/PopStub.swift" "$STAGE/KeyStub.swift" \
  App/UI/MeetingSidePanelSurface.swift App/UI/PanelTextSize.swift App/UI/PanelTextSizeRules.swift App/UI/ParticipantConsole/MeetingPeopleView.swift App/UI/ParticipantConsole/ParticipantActionRules.swift \
  App/UI/ParticipantConsole/WaitingRoomSection.swift App/UI/ParticipantConsole/WaitingAdmitRules.swift App/Zoom/MeetingRoomLedgers.swift \
  App/UI/MeetingMenuSpec.swift App/UI/MeetingTheme.swift App/UI/VisibilitySymbols.swift \
  App/UI/PresentMenuSpec.swift $HOME_RULES_FILES App/Zoom/MeetingShareRules.swift App/Stage/CameraState.swift
finish
