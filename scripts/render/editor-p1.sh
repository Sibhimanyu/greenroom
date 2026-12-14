#!/bin/bash
# The editor's lane timeline off screen with staged data: Voices collapsed (with its summary),
# expanded with 8 people (the list scrolls inside its cap), a cut, a speed change, marked clips,
# music and a picked stretch; a plain take (no marks, no voices); a narrow page; the side panel's
# two switches. Light and dark (docs/specs/editor-redesign.md R15 to R30).
# Usage: scripts/render/editor-p1.sh [outdir] (default $TMPDIR/greenroom-render/editor-p1)
NAME=editor-p1; source "$(dirname "$0")/lib.sh"
write_brand
# CameraMark is the one piece of EditorViewerDirect.swift the lanes draw; the rest needs the whole EditorViewModel.
{ echo "import Foundation"; sed -n '/^\/\/\/ A diamond on the Camera lane/,$p' App/Editor/EditorViewerDirect.swift; } > "$STAGE/CameraMark.swift"
render editor-p1-render editor-p1-main.swift "$STAGE/Brand.swift" \
  App/Editor/TimelineLanesView.swift App/Editor/TimelineLaneRules.swift App/Editor/EditorVoicesView.swift \
  App/Editor/EditorVoices.swift App/Editor/VoiceTracksRules.swift App/Recording/VoiceRules.swift \
  App/Editor/EditorTheme.swift App/UI/SessionDetailRules.swift App/Editor/InspectorRules.swift App/Editor/TakeJoinRules.swift App/Editor/LayerEditUIRules.swift "$STAGE/CameraMark.swift" App/Editor/LayerEdits.swift App/Stage/CameraState.swift App/Stage/CameraBackgroundChoice.swift App/Editor/ViewerDirectRules.swift App/Editor/LayerRecomposeRules.swift App/Editor/EditSequence.swift App/Recording/StageEncoderRules.swift App/Stage/StageLayout.swift App/Stage/StageRenderer.swift App/Stage/GreenScreenKey.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Stage/AudioOnlyCard.swift App/Stage/PresenceGeometry.swift App/Stage/StageFrame.swift App/Recording/LayerTimeline.swift App/Recording/LayerRules.swift App/Stage/WebcamShape.swift App/UI/VisibilitySymbols.swift
finish
