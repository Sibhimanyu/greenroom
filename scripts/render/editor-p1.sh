#!/bin/bash
# The editor's lane timeline off screen with staged data: Voices collapsed (with its summary),
# expanded with 8 people (the list scrolls inside its cap), a cut, a speed change, marked clips,
# music and a picked stretch; a plain take (no marks, no voices); a narrow page; the side panel's
# two switches. Light and dark (docs/specs/editor-redesign.md R15 to R30).
# Usage: scripts/render/editor-p1.sh [outdir] (default $TMPDIR/greenroom-render/editor-p1)
NAME=editor-p1; source "$(dirname "$0")/lib.sh"
write_brand
render editor-p1-render editor-p1-main.swift "$STAGE/Brand.swift" \
  App/Editor/TimelineLanesView.swift App/Editor/TimelineLaneRules.swift App/Editor/EditorVoicesView.swift \
  App/Editor/EditorVoices.swift App/Editor/VoiceTracksRules.swift App/Recording/VoiceRules.swift \
  App/Editor/EditorTheme.swift App/UI/SessionDetailRules.swift
finish
