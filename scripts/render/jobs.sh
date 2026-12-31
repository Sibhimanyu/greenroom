#!/bin/bash
# The Activity list as the menu bar popout and the toolbar's popover draw it (JobViews): two jobs running, one waiting,
# one failed, finished ones below, light and dark. Staged data only; no app launch.
# Usage: scripts/render/jobs.sh [outdir]   (default $TMPDIR/greenroom-render/jobs)
NAME=jobs; source "$(dirname "$0")/lib.sh"
write_brand
render jobs-render jobs-main.swift "$STAGE/Brand.swift" App/Jobs/JobRules.swift App/Jobs/JobViews.swift
finish
