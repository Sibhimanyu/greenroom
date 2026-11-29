#!/bin/bash
# The editor's Voices section off screen, sample lanes, light and dark, plus the
# switch-off and missing-file states (docs/specs/editor-voice-tracks.md R1, R7).
# Usage: scripts/render/editor-voices.sh [outdir] (default $TMPDIR/greenroom-render/editor-voices)
NAME=editor-voices; source "$(dirname "$0")/lib.sh"
write_brand
printf 'import SwiftUI\nenum Collapse { static var animation: Animation? { nil } }\n' > "$STAGE/CollapseStub.swift"
render editor-voices-render editor-voices-main.swift "$STAGE/Brand.swift" "$STAGE/CollapseStub.swift" \
  App/Editor/EditorVoicesView.swift App/Editor/EditorVoices.swift App/Editor/VoiceTracksRules.swift \
  App/Recording/VoiceRules.swift
finish
