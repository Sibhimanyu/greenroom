#!/bin/bash
# A take's Chat and Voices tabs off screen, sample data, light and dark
# (docs/specs/recording-voices-and-chat.md R9). Usage: scripts/render/voices-chat.sh [outdir]
# (default $TMPDIR/greenroom-render/voices-chat)
NAME=voices-chat; source "$(dirname "$0")/lib.sh"
write_brand
# SettingsKit pulls the tile styles; the panels only need how a collapse moves.
printf 'import SwiftUI\nenum Collapse { static var animation: Animation? { nil } }\n' > "$STAGE/CollapseStub.swift"
render voices-chat-render voices-chat-main.swift "$STAGE/Brand.swift" \
  App/UI/SessionChatVoicesView.swift App/UI/SessionDetailRules.swift "$STAGE/CollapseStub.swift" \
  App/UI/Segmented.swift App/UI/SegmentedMath.swift \
  App/Recording/ChatLogRules.swift App/Recording/VoiceRules.swift
finish
