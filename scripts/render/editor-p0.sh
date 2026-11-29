#!/bin/bash
# The Watch page's "Takes and clips" list off screen: sample takes with clips nested, a
# custom name, an edited version, and the rename state; light and dark
# (docs/specs/editor-redesign.md R14).
# Usage: scripts/render/editor-p0.sh [outdir] (default $TMPDIR/greenroom-render/editor-p0)
NAME=editor-p0; source "$(dirname "$0")/lib.sh"
write_brand
render editor-p0-render editor-p0-main.swift "$STAGE/Brand.swift" \
  App/UI/SessionTakesList.swift App/UI/TakesAndClipsRules.swift App/UI/SessionDetailRules.swift
finish
