#!/bin/bash
# Share off is just me; one camera tile (studio-recording R18), off screen, sample data only:
# the Home dock row (share on and off), the Share pop-out (on and off) and the merged Camera
# pop-out (share on: shape, background; share off: shape folded, background stays), the Workspace pop-out
# (Arrange my windows on, off, and off with none saved; R26) and the dock with that tile off, light and dark.
# Usage: scripts/render/tiles.sh [outdir]   (default $TMPDIR/greenroom-render/tiles)
NAME=tiles; source "$(dirname "$0")/lib.sh"
stage_layouts
# HomeView's private dock structs, copied out between their doc comments (the view is coordinator-bound).
range() {
  local s e; s=$(grep -n "^$1" App/UI/HomeView.swift | head -1 | cut -d: -f1); e=$(grep -n "^$2" App/UI/HomeView.swift | head -1 | cut -d: -f1)
  [ -n "$s" ] && [ -n "$e" ] || { echo "render: HomeView.swift markers moved: '$1' / '$2'" >&2; exit 1; }
  sed -n "${s},$((e-1))p" App/UI/HomeView.swift
}
{ echo "import SwiftUI"
  range '/// Watches the microphone monitor on its own' '/// Wraps its children onto'
  range '/// A dock button: no box at rest' '/// White wherever the picture'
} | sed 's/^private struct/struct/' > "$STAGE/HomeDock.swift"
render tiles-render tiles-main.swift $LAYOUT_FILES "$STAGE/HomeDock.swift" App/Audio/MicLevelMonitor.swift App/UI/WorkspacePopout.swift App/Layout/WorkspaceSwitchRules.swift App/UI/HomeMicBar.swift App/UI/MicBarRules.swift App/Stage/StudioStartRules.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift
finish
