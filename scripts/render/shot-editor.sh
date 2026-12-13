#!/bin/bash
# The shot editor (Settings > Studio > Shots, studio-recording R33) off screen, SAMPLE data only (labelled role cards,
# never a real camera frame or screen): a custom shot with a box selected, the canvas inspector, a built-in that was
# edited (Reset to default), the plain library; light and dark.
# Usage: scripts/render/shot-editor.sh [outdir]   (default $TMPDIR/greenroom-render/shot-editor)
NAME=shot-editor; source "$(dirname "$0")/lib.sh"
write_brand
# The real Collapsible (SettingsKit's first 117 lines); the geometry and the card are the workspace editor's own files.
sed -n 1,117p App/UI/SettingsKit.swift > "$STAGE/Collapse.swift"
render shot-editor-render shot-editor-main.swift "$STAGE/Brand.swift" "$STAGE/Collapse.swift" \
  App/UI/ShotEditor/ShotEditorView.swift App/UI/ShotEditor/ShotEditorCanvas.swift App/UI/LayoutCard.swift \
  App/Stage/ShotDesign.swift App/Stage/ShotEditorRules.swift App/Stage/DirectorRules.swift \
  App/Layout/UnitRect.swift \
  App/UI/Segmented.swift App/UI/SegmentedMath.swift App/UI/Tiles.swift App/UI/TileAppearance.swift
finish
