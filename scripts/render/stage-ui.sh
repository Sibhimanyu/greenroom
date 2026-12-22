#!/bin/bash
# The Stage console's left rail (at 230, 280 and 340 wide) and the Questions card (at 240, 300 and 380 wide) on their own, light and dark,
# sample data only. Same sources as stage-console.sh; STAGE_UI makes its tool draw just these.
# Usage: scripts/render/stage-ui.sh [outdir]   (default $TMPDIR/greenroom-render/stage-ui)
export STAGE_UI=1 NAME=stage-ui
source "$(dirname "$0")/stage-console.sh"
