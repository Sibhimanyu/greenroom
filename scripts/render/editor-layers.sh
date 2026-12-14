#!/bin/bash
# The editor's Layers row off screen, in each state: switch off, on, and the disabled row with its one line
# (docs/specs/editor-layers.md R1, R2). Light and dark.
# Usage: scripts/render/editor-layers.sh [outdir] (default $TMPDIR/greenroom-render/editor-layers)
NAME=editor-layers; source "$(dirname "$0")/lib.sh"
write_brand
render editor-layers-render editor-layers-main.swift "$STAGE/Brand.swift" App/Editor/EditorLayersView.swift App/Editor/EditorLayers.swift App/Recording/StageEncoderRules.swift App/Editor/LayerRecomposeRules.swift App/Editor/LayerEdits.swift App/Recording/LayerRules.swift App/Recording/LayerTimeline.swift App/Editor/EditSequence.swift App/Stage/StageFrame.swift App/Stage/StageLayout.swift App/Stage/WebcamShape.swift App/Stage/PresenceGeometry.swift App/Stage/CameraBackgroundChoice.swift App/Stage/StageRenderer.swift App/Stage/GreenScreenKey.swift App/Stage/AudioOnlyCard.swift App/Editor/LayerEditUIRules.swift App/Editor/EditComposition.swift App/Editor/TakeComposeSource.swift App/Editor/ViewerDirectRules.swift App/Editor/TimelineLaneRules.swift App/Editor/LayerCompositor.swift App/Editor/LayerFrameRebuilder.swift App/Stage/CameraEffects.swift App/Stage/MainPersonSelector.swift App/Recording/VoiceRules.swift App/Editor/VoiceTracksRules.swift
finish
