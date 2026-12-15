#!/bin/bash
# Share off is just me; one camera tile (studio-recording R18), off screen, sample data only:
# the Home dock row (share on and off), the Share pop-out (on and off) and the merged Camera
# pop-out (share on: shape, background; share off: shape folded, background stays), the Workspace pop-out
# (Arrange my windows on, off, and off with none saved; R26) and the dock with that tile off, light and dark.
# Usage: scripts/render/tiles.sh [outdir]   (default $TMPDIR/greenroom-render/tiles)
NAME=tiles; source "$(dirname "$0")/lib.sh"
stage_layouts
# The dock buttons and mic meters are their own file now (App/UI/HomeDock.swift).
render tiles-render tiles-main.swift $LAYOUT_FILES App/UI/HomeDock.swift App/Audio/MicLevelMonitor.swift App/UI/WorkspacePopout.swift App/UI/HomeMicBar.swift App/UI/MicBarRules.swift App/Stage/StudioStartRules.swift App/Stage/StudioPageRules.swift App/Stage/RecordTileRules.swift
finish
