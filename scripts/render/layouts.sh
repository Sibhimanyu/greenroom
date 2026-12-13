#!/bin/bash
# Settings -> Workspaces to PNGs, off screen, sample data: the page in its states (one and
# two displays, inspectors, "Add a window", scrolling strip). A workspace only tiles windows
# (layouts-builder R50): no camera, no share, no Preview: Everyone.
# Usage: scripts/render/layouts.sh [outdir]   (default $TMPDIR/greenroom-render/layouts)
NAME=layouts; source "$(dirname "$0")/lib.sh"
stage_layouts
render layouts-render layouts-main.swift $LAYOUT_FILES
finish
