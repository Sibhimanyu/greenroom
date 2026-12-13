#!/bin/bash
# Home's More pop-out, light and dark, off screen, sample data only (the Debug list, Account included).
# Usage: scripts/render/more-panel.sh [outdir]   (default $TMPDIR/greenroom-render/more-panel)
NAME=more-panel; source "$(dirname "$0")/lib.sh"
stage_layouts
render more-panel-render more-panel-main.swift $LAYOUT_FILES App/UI/HomeMorePanel.swift App/Layout/WorkspaceSwitchRules.swift App/Stage/OverlayRules.swift App/Stage/DirectorRules.swift App/Stage/ShotDesign.swift App/Stage/StudioStartRules.swift
finish
